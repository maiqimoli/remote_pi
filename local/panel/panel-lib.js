// panel-lib.js — 共享引擎(常量/会话扫描/聚合/collect/价目)
const fs = require('fs');
const path = require('path');
const os = require('os');
const http = require('http');
const net = require('net');
const crypto = require('crypto');
const { execFile } = require('child_process');
const readline = require('readline');

const PATCH_DIR = path.join(os.homedir(), '.pi', 'remote-pi', 'patches');
const SESSIONS_ROOT = path.join(os.homedir(), '.pi', 'agent', 'sessions');
const SUPERVISOR_SOCK = path.join(os.homedir(), '.pi', 'remote', 'supervisor.sock');
const TOKEN_FILE = path.join(PATCH_DIR, '.panel-token');
const PASS_FILE = path.join(PATCH_DIR, '.panel-pass');
const PRICES_FILE = path.join(PATCH_DIR, 'usage-prices.json');
const RP_CANDIDATES = [
  path.join(os.homedir(), '.pi', 'agent', 'npm', 'node_modules', 'remote-pi', 'dist', 'daemon', 'control_protocol.js'),
  '/opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/daemon/control_protocol.js',
];
const DEFAULT_PORT = 18789;
const DAYS = 30;
const ACTIVE_MS = 5 * 60e3;
const MIBOOK_CMD = 'node $HOME/.pi/remote-pi/patches/pi-usage-panel.js';
const MACHINES = [{ key: 'kali', label: 'KaLi' }, { key: 'mibook', label: 'Mi-Book' }];
const SESSION_FILE_RE = /^\d{4}-\d{2}-\d{2}T.+\.jsonl$/;
const CTL_OPS = ['list', 'status', 'start_all', 'stop_all', 'restart_all', 'start', 'stop', 'restart', 'send', 'register'];

process.on('uncaughtException', e => console.error('[panel]', e.message));

function textOf(content) {
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) return content.filter(c => c && c.type === 'text').map(c => c.text || '').join(' ');
  return '';
}

function supervisorRequest(opObj, timeoutMs) {
  return new Promise(resolve => {
    let cp = null;
    for (const p of RP_CANDIDATES) { try { cp = require(p); break; } catch (e) {} }
    const line = cp ? cp.encodeRequest(opObj) : JSON.stringify(opObj);
    const s = net.connect(SUPERVISOR_SOCK, () => s.write(line + '\n'));
    let buf = '', done = false;
    const finish = v => { if (!done) { done = true; try { s.destroy(); } catch (e) {} resolve(v); } };
    s.on('data', d => {
      buf += d;
      const i = buf.indexOf('\n');
      if (i < 0) return;
      const out = buf.slice(0, i).trim();
      if (!out) return;
      try {
        const r = cp ? cp.parseReply(out) : JSON.parse(out);
        finish(r && r.ok !== false ? (r.data !== undefined ? r.data : r) : { error: r });
      } catch (e) { finish({ error: 'parse: ' + e.message }); }
    });
    s.on('error', e => finish({ error: 'sock: ' + e.message }));
    setTimeout(() => finish({ error: 'timeout' }), timeoutMs || 8000).unref();
  });
}

function scanSessionFile(fp, st) {
  return new Promise(resolve => {
    const agg = { file: fp, project: path.basename(path.dirname(fp)), cwd: null, title: '', msgs: 0, models: {}, daily: {}, inTok: 0, outTok: 0, cacheRead: 0, cacheWrite: 0, reasoning: 0, totalTok: 0, cost: 0, firstTs: null, lastTs: null, startTs: null, sub: false, parent: null };
    const rl = readline.createInterface({ input: fs.createReadStream(fp, { encoding: 'utf8' }), crlfDelay: Infinity });
    rl.on('line', line => {
      if (!line || line[0] !== '{') return;
      let e; try { e = JSON.parse(line); } catch (err) { return; }
      if (!agg.cwd && e.cwd && typeof e.cwd === 'string') agg.cwd = e.cwd;
      if (e.type === 'session' && e.timestamp && !agg.startTs) agg.startTs = e.timestamp;
      if (!agg.parent && e.parentSession && typeof e.parentSession === 'string') { agg.sub = true; agg.parent = path.basename(e.parentSession, '.jsonl'); agg.project = path.basename(path.dirname(e.parentSession)); }
      if (agg.startTs && e.timestamp && e.timestamp < agg.startTs) return;
      const m = e.message || {};
      const usage = m.usage || e.usage;
      if (usage && typeof usage === 'object') {
        agg.inTok += usage.input | 0;
        agg.outTok += usage.output | 0;
        agg.cacheRead += usage.cacheRead | 0;
        agg.cacheWrite += usage.cacheWrite | 0;
        agg.reasoning += usage.reasoning | 0;
        agg.totalTok += usage.totalTokens | 0;
        const c = usage.cost;
        const ct = (c && typeof c.total === 'number' && c.total > 0) ? c.total : 0;
        agg.cost += ct;
        const model = m.model || e.model;
        if (model) {
          const mo = agg.models[model] || (agg.models[model] = { n: 0, in: 0, out: 0, cacheRead: 0, total: 0, cost: 0 });
          mo.n++; mo.in += usage.input | 0; mo.out += usage.output | 0; mo.cacheRead += usage.cacheRead | 0; mo.total += usage.totalTokens | 0; mo.cost += ct;
        }
        if (m.role === 'assistant' || usage.totalTokens) agg.msgs++;
        let ts = e.timestamp;
        if (typeof ts === 'string') ts = Date.parse(ts);
        if (typeof ts === 'number' && ts > 1e12) {
          const day = new Date(ts).toISOString().slice(0, 10);
          const d = agg.daily[day] || (agg.daily[day] = { msgs: 0, in: 0, out: 0, cacheRead: 0, total: 0, cost: 0 });
          d.msgs++; d.in += usage.input | 0; d.out += usage.output | 0; d.cacheRead += usage.cacheRead | 0; d.total += usage.totalTokens | 0; d.cost += ct;
        }
      }
      if (!agg.title && m.role === 'user') {
        const t = textOf(m.content).trim();
        if (t) agg.title = t.replace(/\s+/g, ' ').slice(0, 80);
      }
      let ts = e.timestamp;
      if (typeof ts === 'string') ts = Date.parse(ts);
      if (typeof ts === 'number' && ts > 1e12) {
        if (!agg.firstTs || ts < agg.firstTs) agg.firstTs = ts;
        if (!agg.lastTs || ts > agg.lastTs) agg.lastTs = ts;
      }
    });
    rl.on('close', () => {
      agg.mtime = st.mtimeMs;
      agg.active = (Date.now() - st.mtimeMs) < ACTIVE_MS || (agg.lastTs && (Date.now() - agg.lastTs) < ACTIVE_MS);
      if (!agg.title) agg.title = path.basename(fp, '.jsonl');
      const mk = Object.entries(agg.models).sort((a, b) => b[1].total - a[1].total);
      agg.mainModel = mk.length ? mk[0][0] : '-';
      agg.modelNote = mk.length > 1 ? '+' + (mk.length - 1) : '';
      resolve(agg);
    });
  });
}

function mergeAgg(target, s) {
  target.msgs += s.msgs; target.inTok += s.inTok; target.outTok += s.outTok; target.cacheRead += s.cacheRead; target.cacheWrite += s.cacheWrite; target.reasoning += s.reasoning; target.totalTok += s.totalTok; target.cost = Math.round((target.cost + s.cost) * 1e6) / 1e6;
  for (const k of Object.keys(s.models)) {
    const t = target.models[k] || (target.models[k] = { n: 0, in: 0, out: 0, cacheRead: 0, total: 0, cost: 0 });
    const v = s.models[k]; t.n += v.n; t.in += v.in; t.out += v.out; t.cacheRead += v.cacheRead; t.total += v.total; t.cost = Math.round((t.cost + v.cost) * 1e6) / 1e6;
  }
  for (const k of Object.keys(s.daily)) {
    const t = target.daily[k] || (target.daily[k] = { msgs: 0, in: 0, out: 0, cacheRead: 0, total: 0, cost: 0 });
    const v = s.daily[k]; t.msgs += v.msgs; t.in += v.in; t.out += v.out; t.cacheRead += v.cacheRead; t.total += v.total; t.cost = Math.round((t.cost + v.cost) * 1e6) / 1e6;
  }
}

async function collect(days) {
  days = days || DAYS;
  const sessions = [];
  let dirs = [];
  try { dirs = fs.readdirSync(SESSIONS_ROOT, { withFileTypes: true }).filter(d => d.isDirectory()).map(d => d.name); } catch (e) {}
  const cutoff = Date.now() - days * 86400e3;
  for (const name of dirs) {
    const projDir = path.join(SESSIONS_ROOT, name);
    let files = [];
    try { files = fs.readdirSync(projDir).filter(f => SESSION_FILE_RE.test(f)); } catch (e) { continue; }
    for (const f of files) {
      const fp = path.join(projDir, f);
      let st; try { st = fs.statSync(fp); } catch (e) { continue; }
      if (st.mtimeMs < cutoff) continue;
      try { sessions.push(await scanSessionFile(fp, st)); } catch (e) {}
    }
    let stems = [];
    try { stems = fs.readdirSync(projDir, { withFileTypes: true }).filter(d => d.isDirectory()).map(d => d.name); } catch (e) {}
    for (const stem of stems) {
      let fks = [];
      try { fks = fs.readdirSync(path.join(projDir, stem, 'forks'), { withFileTypes: true }).filter(d => d.isDirectory()).map(d => d.name); } catch (e) { continue; }
      for (const fu of fks) {
        let cfs = [];
        try { cfs = fs.readdirSync(path.join(projDir, stem, 'forks', fu)).filter(f => SESSION_FILE_RE.test(f)); } catch (e) { continue; }
        for (const f of cfs) {
          const fp = path.join(projDir, stem, 'forks', fu, f);
          let st; try { st = fs.statSync(fp); } catch (e) { continue; }
          if (st.mtimeMs < cutoff) continue;
          try { sessions.push(await scanSessionFile(fp, st)); } catch (e) {}
        }
      }
    }
  }
  sessions.sort((a, b) => (b.lastTs || b.mtime) - (a.lastTs || a.mtime));
  const models = {}, daily = {};
  const totals = { msgs: 0, inTok: 0, outTok: 0, cacheRead: 0, cacheWrite: 0, reasoning: 0, totalTok: 0, cost: 0, models: models, daily: daily };
  for (const s of sessions) mergeAgg(totals, s);
  delete totals.models; delete totals.daily;
  return { host: os.hostname(), generatedAt: new Date().toISOString(), windowDays: days, supervisor: await supervisorRequest({ op: 'status' }, 2500), sessions: sessions, totals: totals, models: models, daily: daily };
}

function loadPrices() { try { return JSON.parse(fs.readFileSync(PRICES_FILE, 'utf8')); } catch (e) { return null; } }
module.exports={fs,path,os,http,net,crypto,execFile,readline,PATCH_DIR,SESSIONS_ROOT,SUPERVISOR_SOCK,TOKEN_FILE,PASS_FILE,PRICES_FILE,RP_CANDIDATES,DEFAULT_PORT,DAYS,ACTIVE_MS,MIBOOK_CMD,MACHINES,SESSION_FILE_RE,CTL_OPS,textOf,supervisorRequest,scanSessionFile,mergeAgg,collect,loadPrices};
