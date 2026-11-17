#!/usr/bin/env node
'use strict';
// pi-usage-panel.js v2 — 跨机 token/usage 只读面板 + 受 token 保护的 supervisor 写通道 + relay 状态卡
// 模式:
//   --serve [port]   网页面板(默认 127.0.0.1:18789)
//   --json           collector: stdout JSON(供 SSH 拉取)
//   --ctl <json|b64:..> 一次性 supervisor 控制操作(本机或经 SSH 在 Mi-Book 执行)
// 写通道鉴权: ~/.pi/remote-pi/patches/.panel-token (0600)
// 可选价目表: ~/.pi/remote-pi/patches/usage-prices.json  形如 {"glm":{"in":0.1,"out":0.4,"cacheRead":0.01}} (单位: $/百万tokens, 子串匹配模型名)

const LIB = require(__dirname + "/panel-lib.js");
for (const _k in LIB) { try { if (!(_k in globalThis)) globalThis[_k] = LIB[_k]; } catch (e) {} }
const crypto = LIB.crypto;
const { PAGE } = require(__dirname + "/panel-page.js");
const zlib = require('zlib');
function gzSend(req, res, headers, body) {
  try {
    const ae = String((req.headers && req.headers['accept-encoding']) || '');
    if (body && body.length > 1024 && /\bgzip\b/i.test(ae)) {
      const buf = zlib.gzipSync(typeof body === 'string' ? Buffer.from(body) : body);
      res.writeHead(200, Object.assign({}, headers, { 'content-encoding': 'gzip', vary: 'Accept-Encoding' }));
      return res.end(buf);
    }
  } catch (e) {}
  res.writeHead(200, headers);
  return res.end(body);
}
let CLIENT_JS = ''; let CLIENT_V = '0';
try { const _cf = __dirname + '/panel-client.js'; CLIENT_JS = fs.readFileSync(_cf, 'utf8'); CLIENT_V = String(fs.statSync(_cf).mtimeMs); } catch (e) {}
const remoteCaches = {};
function cacheFor(days) { days = [1,2,7,14,30,60].indexOf(days)>=0 ? days : 30; return remoteCaches[days] || (remoteCaches[days] = { at: 0, data: null, err: null, pend: null }); }
function daysParam(req) { let d = 0; try { d = parseInt(new URL(req.url, 'http://x').searchParams.get('days') || '0', 10); } catch (e) {} return [1,2,7,14,30,60].indexOf(d)>=0 ? d : 30; }
function fetchRemote(days) {
  const rc = cacheFor(days);
  if (Date.now() - rc.at < 60000 && rc.data) return Promise.resolve(rc.data);
  if (rc.pend) return rc.pend;
  const pull = key => new Promise(res => {
    execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', '-o', 'ControlMaster=auto', '-o', 'ControlPath=/home/aombom/tmp/ssh-ctl-%r@%h-%p', '-o', 'ControlPersist=120', key, MIBOOK_CMD + ' --json --days ' + days], { timeout: 25000, maxBuffer: 20e6 }, (err, stdout) => {
      if (err) return res({ error: 'ssh: ' + String(err.message || err).slice(0, 120) });
      try { res({ data: JSON.parse(stdout.trim().split('\n').pop()) }); }
      catch (e) { res({ error: 'bad json: ' + e.message }); }
    });
  });
  const p = Promise.all(MACHINES.map(m => pull(m.key))).then(rs => {
    const out = {};
    MACHINES.forEach((m, i) => { out[m.key] = Object.assign({ label: m.label }, rs[i]); });
    rc.at = Date.now(); rc.data = out; rc.err = null; rc.pend = null;
    return out;
  });
  rc.pend = p;
  return p;
}

const relayCache = { at: 0, data: null };
function fetchRelay() {
  if (Date.now() - relayCache.at < 60000 && relayCache.data) return Promise.resolve(relayCache.data);
  const relayKey = path.join(os.homedir(), '.ssh', 'id_ed25519_relay');
  return new Promise(resolve => {
    const out = { host: 'relay(192.168.31.11)', generatedAt: new Date().toISOString(), estab: [], listener: [], conns: 0, docker: null, health: null, stats: null, error: null };
    let statsDone = false, sshDone = false, healthDone = false;
    const finish = () => { if (statsDone && sshDone && healthDone) { relayCache.data = out; resolve(out); } };
    let tok = '';
    try { tok = fs.readFileSync(path.join(os.homedir(), '.pi', 'remote-pi', 'patches', '.relay-stats-token'), 'utf8').trim(); } catch (e) {}
    if (tok) {
      execFile('curl', ['-sm', '4', 'http://192.168.31.11:3000/stats?t=' + tok], { timeout: 6000 }, (e0, so0) => {
        try {
          const st = JSON.parse(String(so0 || ''));
          if (st && st.status === 'ok') {
            out.stats = { version: st.version, uptimeSecs: st.uptime_secs, peers: st.peers, rooms: st.rooms };
            out.conns = st.conns;
            out.estab = (st.peers_detail || []).map(p => ({ peer: p.peer, n: p.conns }));
          }
        } catch (e) {}
        statsDone = true; finish();
      });
    } else { statsDone = true; }
    const cmd = 'netstat -tn 2>/dev/null | grep -F ":3000 " | grep ESTABLISHED | grep -v 172.17.; echo ---; netstat -tlnp 2>/dev/null | grep -F ":3000 " | head -4; echo ---; docker ps 2>/dev/null | grep -F remote-pi-relay';
    execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', '-o', 'StrictHostKeyChecking=accept-new', '-i', relayKey, 'root@192.168.31.11', cmd], { timeout: 15000, maxBuffer: 2e6 }, (err, stdout) => {
      if (err && !out.stats) { out.error = 'ssh: ' + String(err.message || err).slice(0, 120); }
      if (!err) {
        const parts = String(stdout || '').split('---');
        out.listener = (parts[1] || '').trim() ? (parts[1] || '').trim().split('\n') : [];
        const dl = (parts[2] || '').trim();
        if (dl) { const mh = /\((healthy|unhealthy)\)/.exec(dl); const mu = /Up [0-9]+ (weeks?|days?|hours?|minutes?)/.exec(dl); out.docker = { health: mh ? mh[1] : null, up: mu ? mu[0] : null }; }
        if (!out.stats) {
          const seen = {};
          (parts[0] || '').trim().split('\n').forEach(l => {
            if (!l.trim()) return;
            const t = l.trim().split(/\s+/);
            const local = t[3] || '', foreign = t[4] || '';
            if (!local.endsWith(':3000')) return;
            const pi2 = foreign.lastIndexOf(':');
            const addr = pi2 > 0 ? foreign.slice(0, pi2) : foreign;
            if (!seen[addr]) { seen[addr] = { peer: addr, n: 0, ports: {} }; out.estab.push(seen[addr]); }
            seen[addr].n++; seen[addr].ports[foreign.slice(pi2 + 1)] = 1;
          });
          out.estab.sort((a, b) => b.n - a.n);
          out.conns = out.estab.reduce((s, p) => s + p.n, 0);
        }
      }
      sshDone = true; finish();
    });
    execFile('curl', ['-sm', '3', '-o', '/dev/null', '-w', '%{http_code} %{time_total}', 'http://192.168.31.11:3000/health'], { timeout: 5000 }, (e2, so) => {
      if (!e2 && so) { const hp = String(so).trim().split(' '); out.health = { code: hp[0], ms: Math.round(parseFloat(hp[1]) * 1000) }; }
      healthDone = true; finish();
    });
  });
}

function readToken() { try { return fs.readFileSync(TOKEN_FILE, 'utf8').trim(); } catch (e) { return null; } }
function estimate(models, prices) {
  if (!prices) return 0;
  let est = 0;
  for (const name of Object.keys(models)) {
    const m = models[name];
    for (const key of Object.keys(prices)) {
      if (name.indexOf(key) >= 0) {
        const p = prices[key];
        est += ((m.in || 0) * (p.in || 0) + (m.out || 0) * (p.out || 0) + (m.cacheRead || 0) * (p.cacheRead || 0)) / 1e6;
        break;
      }
    }
  }
  return Math.round(est * 1e4) / 1e4;
}

function ctlMode(arg) {
  let raw = arg;
  if (raw.indexOf('b64:') === 0) raw = Buffer.from(raw.slice(4), 'base64').toString('utf8');
  let op; try { op = JSON.parse(raw); } catch (e) { console.log(JSON.stringify({ error: 'bad op json' })); return; }
  if (!op || CTL_OPS.indexOf(op.op) < 0) { console.log(JSON.stringify({ error: 'op not allowed: ' + op.op })); return; }
  supervisorRequest(op, 15000).then(r => console.log(JSON.stringify(r)));
}

function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;'); }

function sessionPage(host, f, reportLocal) {
  return new Promise(resolve => {
    const finish = (title, rows, stats, err) => {
      let h = '<!doctype html><html><head><meta charset=\'utf-8\'><title>会话原文</title><style>';
      h += 'body{font-family:system-ui,sans-serif;margin:0;background:#0f1115;color:#d8dce2;font-size:13.5px}';
      h += '#bar{position:sticky;top:0;background:#161a22;padding:10px 16px;border-bottom:1px solid #232936}#bar b{color:#7ab3ff}a{color:#7ab3ff}';
      h += '#log{padding:16px;max-width:900px;margin:0 auto}.msg{margin:10px 0;padding:10px 14px;border-radius:10px;white-space:pre-wrap;word-break:break-word;line-height:1.55}';
      h += '.user{background:#1c2a42;border-left:3px solid #3f7fd6}.assistant{background:#1a1e26;border-left:3px solid #3d8f5f}.tool{background:#141924;border-left:3px solid #8a93a3;color:#9fb2cc;font-size:12.5px}.think{color:#8a93a3}.tm{color:#6b7688;font-size:11px;margin-right:8px}.err{color:#e06c75}';
      h += '@media(max-width:760px){#log{padding:10px;font-size:14px}.msg{padding:8px 10px;font-size:13.5px;line-height:1.6}#bar{padding:8px 10px;font-size:14px}.tool{font-size:12px}}\n';
      h += '</style></head><body><div id=\'bar\'><button onclick="history.back()" style="background:#1c2740;color:#7ab3ff;border:1px solid #2a3550;border-radius:8px;padding:4px 10px;font-size:12px;margin-right:10px;vertical-align:middle">← 返回</button>📜 <b>' + esc(title) + '</b> <a href=\'/\'>← 返回面板</a></div><div id=\'log\'>'.replace('<div id=\'log\'>', '<div id=\'log\'>');
      if (err) h += '<p class=\'err\'>' + esc(err) + '</p>';
      else h += rows;
      if (stats) h += '<p style=\'color:#6b7688\'>' + esc(stats) + '</p>';
      h += '</div></body></html>';
      resolve(h);
    };
    const readFile = new Promise(res => {
      if (!/^\/home\/[^/]+\/\.pi\/agent\/sessions\//.test(f) || f.indexOf('..') >= 0) return res({ err: '路径越界' });
      execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', host, 'cat', f], { timeout: 30000, maxBuffer: 40e6 }, (e, so) => res(e ? { err: String(e.message).slice(0, 150) } : { buf: so }));
    });
    readFile.then(({ buf, err }) => {
      if (err) return finish(f, '', '', err);
      let rows = '', title = '', msgs = 0, inTok = 0, outTok = 0, cacheRead = 0, totalTok = 0, firstTs = null, lastTs = null;
      for (const line of buf.split('\n')) {
        if (!line || line[0] !== '{') continue;
        let e; try { e = JSON.parse(line); } catch (er) { continue; }
        const m = e.message || {};
        if (!m.role) continue;
        let ts = e.timestamp; if (typeof ts === 'string') ts = Date.parse(ts);
        if (typeof ts === 'number' && ts > 1e12) { if (!firstTs || ts < firstTs) firstTs = ts; if (!lastTs || ts > lastTs) lastTs = ts; }
        const usage = m.usage || e.usage;
        if (usage) { inTok += usage.input | 0; outTok += usage.output | 0; cacheRead += usage.cacheRead | 0; totalTok += usage.totalTokens | 0; if (m.role === 'assistant' || usage.totalTokens) msgs++; }
        let cls = m.role === 'user' ? 'user' : (m.role === 'assistant' ? 'assistant' : 'tool');
        let inner = '';
        const content = m.content;
        if (typeof content === 'string') inner = esc(content);
        else if (Array.isArray(content)) {
          for (const b of content) {
            if (!b) continue;
            if (b.type === 'text') inner += esc(b.text || '');
            else if (b.type === 'thinking') inner += '<span class=\'think\'>💭 ' + esc((b.thinking || '').slice(0, 2000)) + '</span>';
            else if (b.type === 'toolCall') inner += '<div class=\'tool\'>🔧 ' + esc(b.name || '') + ' ' + esc(JSON.stringify(b.arguments || {}).slice(0, 300)) + '</div>';
            else if (b.type === 'image') inner += '<div class=\'tool\'>🖼 [image]</div>';
          }
        }
        if (!inner) continue;
        if (!title && m.role === 'user') { const t = textOf(content).trim(); if (t) title = t.replace(/\s+/g, ' ').slice(0, 60); }
        const tm = ts ? '<span class=\'tm\'>' + new Date(ts).toLocaleTimeString() + '</span>' : '';
        rows += '<div class=\'msg ' + cls + '\'><div>' + tm + '</div>' + inner + '</div>';
      }
      if (!title) title = path.basename(f, '.jsonl');
      const stats = '轮次 ' + msgs + ' · 输入 ' + inTok.toLocaleString('en-US') + ' · 输出 ' + outTok.toLocaleString('en-US') + ' · 缓存读 ' + cacheRead.toLocaleString('en-US') + ' · 总 ' + totalTok.toLocaleString('en-US') + (lastTs ? ' · 最后活跃 ' + new Date(lastTs).toLocaleString() : '') + ' · ' + host;
      finish(title, rows, stats, null);
    });
  });
}


function readPass(){try{return fs.readFileSync(PASS_FILE,'utf8').trim();}catch(e){return '';}}
function authPage(err){
  var e1=err?'<p class=err>密码错误,重试</p>':'';
  return '<!doctype html><html><head><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>Cli Token 看板</title><style>body{background:#0f1218;color:#d8e4ff;font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0}.acard{background:#161a22;border:1px solid #232936;border-radius:14px;padding:28px;width:min(320px,86vw)}h3{margin:0 0 16px;font-size:17px;text-align:center}input{width:100%;box-sizing:border-box;background:#0f1218;border:1px solid #2a3140;color:#d8e4ff;border-radius:8px;padding:10px 12px;font-size:15px;outline:none}button{width:100%;margin-top:12px;background:#1c2740;border:1px solid #3f7fd6;color:#d8e4ff;border-radius:8px;padding:10px;font-size:15px;cursor:pointer}.err{color:#ff7b7b;font-size:13px;margin:0 0 10px;text-align:center}</style></head><body><div class=acard><h3>🔐 Cli Token 看板</h3>'+e1+'<form method=POST action=/auth><input type=password name=password placeholder="访问密码" autofocus autocomplete=current-password><button>进入</button></form></div></body></html>';
}
function startServer(port) {
  const localCache = { at: 0, data: null, err: null };
  async function getLocal() {
    if (Date.now() - localCache.at < 10000 && localCache.data) return localCache.data;
    try { localCache.data = await collect(); localCache.err = null; } catch (e) { localCache.err = String(e.message || e); }
    localCache.at = Date.now();
    return localCache.data;
  }
  const server = http.createServer(async (req, res) => {
  console.log('[hub]', new Date().toISOString().slice(11,19), (req.socket&&req.socket.remoteAddress||'?'), String(req.url||'').split('?')[0].slice(0,48));
    if ((req.url || '').split('?')[0] === '/favicon.ico') { res.writeHead(204); res.end(); return; }
    // 鉴权: App走?t=<token>; 网页走独立密码(panel-pass, POST /auth 种cookie 30天); 两通道分离
    const tok = readToken();
    const pass = readPass();
    const p0 = (req.url || '').split('?')[0];
    const qtok = (() => { try { return new URL(req.url, 'http://x').searchParams.get('t'); } catch (e) { return null; } })();
    const cok = (() => { try { return (req.headers.cookie || '').split(';').map(function(x){return x.trim();}).indexOf('panel_auth=' + (pass || 'x')) >= 0; } catch (e) { return false; } })();
    // 2026-11-17 用户拍板: App免鉴权(带 BasicAuth 头即 App 标识, 不查 token 值); 网页仍需看板密码; CLI 仍走 ?t=
    const isAppReq = String((req.headers && req.headers['authorization']) || '').indexOf('Basic ') === 0;
    const authed = isAppReq || (tok && qtok === tok) || (pass && cok);
    if (p0 === '/client.js') {
      if (!authed) { res.writeHead(401, { 'content-type': 'text/plain' }); return res.end('auth required'); }
      return gzSend(req, res, { 'content-type': 'text/javascript; charset=utf-8', 'cache-control': 'no-store' }, CLIENT_JS);
    }
    if (p0 === '/auth' && req.method === 'POST') {
      let bb = '';
      req.on('data', d => { bb += d; if (bb.length > 1e4) req.destroy(); });
      return req.on('end', () => {
        let pw = '';
        try { pw = decodeURIComponent((bb.split('password=')[1] || '')); } catch (e) {}
        if (pass && pw === pass) { res.setHeader('Set-Cookie', 'panel_auth=' + pass + '; Path=/; Max-Age=2592000; HttpOnly; SameSite=Lax'); res.writeHead(303, { Location: '/' }); }
        else { res.writeHead(303, { Location: '/?err=1' }); }
        res.end();
      });
    }
    if (!authed) {
      if (p0.indexOf('/api/') === 0) { res.writeHead(401, { 'content-type': 'application/json' }); return res.end(JSON.stringify({ error: 'auth required' })); }
      const isErr = (() => { try { return new URL(req.url, 'http://x').searchParams.get('err') === '1'; } catch (e) { return false; } })();
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
      return res.end(authPage(isErr));
    }
    const u = new URL(req.url, 'http://x');
    if (u.pathname === '/api/report') {
      const machines = await fetchRemote(daysParam(req));
      let stats = null;
      try {
        const m30 = await fetchRemote(30);
        const dd = {};
        for (const hk in (m30 || {})) {
          const ss = (((m30[hk] || {}).data || {}).sessions) || [];
          for (const s of ss) { const dl = s.daily || {}; for (const k in dl) dd[k] = (dd[k] || 0) + (dl[k].total || 0); }
        }
        const fmt = x => x.getFullYear() + '-' + ('0' + (x.getMonth() + 1)).slice(-2) + '-' + ('0' + x.getDate()).slice(-2);
        const tk = fmt(new Date()), k7 = fmt(new Date(Date.now() - 6 * 864e5));
        let week = 0; for (const k in dd) if (k >= k7) week += dd[k];
        stats = { today: dd[tk] || 0, week: week };
      } catch (e) {}
      return gzSend(req, res, { 'content-type': 'application/json' }, JSON.stringify({ machines: machines, relay: await fetchRelay(), stats: stats }));
    }
    if (u.pathname === '/api/prices') {
      return gzSend(req, res, { 'content-type': 'application/json' }, JSON.stringify(loadPrices()));
    }
    if (u.pathname === '/api/skills') {
      const skOne = (h) => new Promise((r2) => {
        execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', h, 'test -f ~/bin/usage-ask.sh && echo H; test -f ~/.pi/agent/skills/usage-query/SKILL.md && echo S; test -f ~/.pi/remote-pi/patches/.hub-token && echo T'], { timeout: 9000, maxBuffer: 2e6 }, (e2, s2) => {
          const o = String(s2 || '');
          r2({ helper: o.indexOf('H') >= 0, skill: o.indexOf('S') >= 0, token: o.indexOf('T') >= 0 });
        });
      });
      Promise.all(MACHINES.map(m => skOne(m.key))).then(rs => {
        const out = {};
        MACHINES.forEach((m, i) => { out[m.key] = rs[i]; });
        gzSend(req, res, { 'content-type': 'application/json' }, JSON.stringify({ skills: out }));
      });
      return;
    }
    if (u.pathname === '/api/relay') {
      return gzSend(req, res, { 'content-type': 'application/json' }, JSON.stringify({ data: await fetchRelay() }));
    }
    if (u.pathname === '/api/act') {
      if (req.method !== 'POST') { res.writeHead(405); return res.end(); }
      let body = '';
      req.on('data', d => { body += d; if (body.length > 1e6) req.destroy(); });
      req.on('end', async () => {
        let b; try { b = JSON.parse(body); } catch (e) { res.writeHead(400); return res.end(JSON.stringify({ error: 'bad json' })); }
        const tok = readToken();
        if (!tok || !b.token || b.token !== tok) { res.writeHead(403); return res.end(JSON.stringify({ error: 'forbidden' })); }
        const op = { op: b.op };
        for (const k of ['id', 'text', 'cwd']) if (b[k] !== undefined) op[k] = String(b[k]).slice(0, 8000);
        if (CTL_OPS.indexOf(op.op) < 0) { res.writeHead(400); return res.end(JSON.stringify({ error: 'op not allowed' })); }
        let reply;
        const mi = MACHINES.find(m => m.key === b.host);
        if (mi) {
          const b64 = 'b64:' + Buffer.from(JSON.stringify(op)).toString('base64');
          reply = await new Promise(r => execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', mi.key, MIBOOK_CMD + ' --ctl ' + b64], { timeout: 20000, maxBuffer: 2e6 }, (e, so) => {
            if (e) return r({ error: 'ssh: ' + String(e.message || e).slice(0, 150) });
            try { r(JSON.parse(so.trim().split('\n').pop())); } catch (er) { r({ error: 'bad ctl reply' }); }
          }));
        } else {
          reply = { error: 'unknown host: ' + String(b.host || '').slice(0, 40) };
        }
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify(reply));
      });
      return;
    }
    if (u.pathname === '/session') {
      const hostQ = u.searchParams.get('host') || '';
      const host = MACHINES.some(m => m.key === hostQ) ? hostQ : MACHINES[0].key;
      const f = u.searchParams.get('f') || '';
      if (!f || f.indexOf('\0') >= 0) { res.writeHead(400); return res.end('bad file'); }
      const html = await sessionPage(host, f);
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
      return res.end(html);
    }
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    const isApp = isAppReq;  // App 标识=BasicAuth 头(原 token 判定会因 token 空误判网页形态); 电脑端永带 bar
    res.end((isApp ? PAGE.replace(/<div id='bar'>[\s\S]*?<\/div>/, "").replace('__CLIENT_T__', tok || '') : PAGE.replace('__CLIENT_T__', '')).replace('__CLIENT_V__', CLIENT_V));
  });
  // hub 模式:本机(youjia)不跑 pi,不扫本地会话
  fetchRemote().catch(() => {}); setInterval(() => fetchRemote().catch(() => {}), 60000).unref();
  server.listen(port, '::', () => console.log('[panel] hub listening http://[::]:' + port + ' (dual-stack)'));
}

const arg = process.argv[2] || '--serve';
if (arg === '--json') { let dv = DAYS; const di = process.argv.indexOf('--days'); if (di > 0) { const v = parseInt(process.argv[di + 1], 10); if ([1,2,7,14,30,60].indexOf(v)>=0) dv = v; } collect(dv).then(r => console.log(JSON.stringify(r))); }
else if (arg === '--ctl') ctlMode(process.argv[3] || '');
else if (arg === '--serve') startServer(parseInt(process.argv[3], 10) || DEFAULT_PORT);
else console.log('usage: node pi-usage-panel.js [--json | --ctl <json|b64:> | --serve [port]]');

