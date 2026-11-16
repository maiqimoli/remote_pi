#!/usr/bin/env node
/**
 * pi-session-live-viewer.js — 只读实时会话视图（桌面浏览器打开即用）
 *
 * 用途: 在浏览器里实时观看某个 pi 会话的对话流(手机 remote-pi 之外的桌面显示方案)。
 * 原理: HTTP + SSE 尾随 pi 的 session JSONL,解析出 user/assistant 消息流。
 * 安全: 只监听 127.0.0.1,只读打开 JSONL,不提供任何写入/接管能力。
 *
 * 用法:
 *   node pi-session-live-viewer.js <session.jsonl> [port]
 *   node pi-session-live-viewer.js latest [port]   # 自动找最近 24h 内活跃的会话
 *
 * 浏览器: http://127.0.0.1:8788
 */

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');

const SESSIONS_DIR = path.join(os.homedir(), '.pi/agent/sessions');

function findLatestSession() {
  let best = null, bestMtime = 0;
  const cutoff = Date.now() - 24 * 3600 * 1000;
  for (const proj of fs.readdirSync(SESSIONS_DIR)) {
    const projDir = path.join(SESSIONS_DIR, proj);
    let st; try { st = fs.statSync(projDir); } catch { continue; }
    if (!st.isDirectory()) continue;
    for (const f of fs.readdirSync(projDir)) {
      if (!f.endsWith('.jsonl')) continue;
      const fp = path.join(projDir, f);
      let s; try { s = fs.statSync(fp); } catch { continue; }
      if (s.isFile() && s.mtimeMs > bestMtime && s.mtimeMs > cutoff) {
        bestMtime = s.mtimeMs; best = fp;
      }
    }
  }
  return best;
}

function resolveTarget(arg) {
  if (arg && arg !== 'latest') return path.resolve(arg);
  const found = findLatestSession();
  if (!found) { console.error('未找到最近 24h 内活跃的会话 JSONL'); process.exit(1); }
  return found;
}

// ---- JSONL → 对话事件解析 ----
// pi 会话 JSONL 每行一个 JSON;兼容常见形态,解析失败的字段原样忽略。
function parseLine(line) {
  let j; try { j = JSON.parse(line); } catch { return null; }
  const out = [];
  const t = j.type || j.role;
  // user / assistant 消息(含嵌套 message 结构)
  const msg = j.message || j;
  const role = msg.role || (t === 'user' ? 'user' : t === 'assistant' ? 'assistant' : null);
  if (role === 'user' || role === 'assistant') {
    let text = '';
    const c = msg.content;
    if (typeof c === 'string') text = c;
    else if (Array.isArray(c)) {
      for (const b of c) {
        if (b.type === 'text') text += b.text;
        else if (b.type === 'thinking') text += '💭 ' + (b.thinking || '');
        else if (b.type === 'toolCall' || b.type === 'tool_use') text += `\n[工具] ${b.name || b.toolName || ''}`;
        else if (b.type === 'toolResult' || b.type === 'tool_result') text += `\n[结果]`;
      }
    }
    if (text.trim()) out.push({ role, text, ts: j.timestamp || j.ts || null });
    return out;
  }
  return null;
}

function extractEvents(filePath, cb) {
  const lines = fs.readFileSync(filePath, 'utf8').split('\n');
  for (const l of lines) {
    if (!l.trim()) continue;
    const evs = parseLine(l);
    if (evs) for (const e of evs) cb(e);
  }
}

const target = resolveTarget(process.argv[2]);
const PORT = parseInt(process.argv[3] || '8788', 10);
let baseOffset = fs.statSync(target).size;
const clients = new Set();

function broadcast(ev) {
  const data = `data: ${JSON.stringify(ev)}\n\n`;
  for (const res of clients) { try { res.write(data); } catch { clients.delete(res); } }
}

// 轮询尾随(简单可靠,500ms)
setInterval(() => {
  let st; try { st = fs.statSync(target); } catch { return; }
  if (st.size < baseOffset) baseOffset = 0; // 会话轮转
  if (st.size === baseOffset) return;
  const fd = fs.openSync(target, 'r');
  const buf = Buffer.alloc(st.size - baseOffset);
  fs.readSync(fd, buf, 0, buf.length, baseOffset);
  fs.closeSync(fd);
  baseOffset = st.size;
  let carry = '';
  for (const line of buf.toString('utf8').split('\n')) {
    const l = carry + line;
    if (!l.trim()) continue;
    try { JSON.parse(l); carry = ''; } catch { carry = l; continue; }
    const evs = parseLine(l);
    if (evs) for (const e of evs) broadcast(e);
  }
}, 500).unref();

const HTML = `<!doctype html><html><head><meta charset="utf-8"><title>pi 会话实时视图</title>
<style>
body{font-family:system-ui,sans-serif;margin:0;background:#0f1115;color:#d8dce2}
#bar{position:sticky;top:0;background:#161a22;padding:10px 16px;font-size:13px;border-bottom:1px solid #232936}
#bar b{color:#7ab3ff} #st{float:right;color:#4fae6b}
#log{padding:16px;max-width:900px;margin:0 auto}
.msg{margin:10px 0;padding:10px 14px;border-radius:10px;white-space:pre-wrap;word-break:break-word;font-size:14px;line-height:1.55}
.user{background:#1c2a42;border-left:3px solid #3f7fd6}
.assistant{background:#1a1e26;border-left:3px solid #3d8f5f}
.think{color:#8a93a3}
</style></head><body>
<div id="bar">📡 <b>${path.basename(target)}</b> <span id="st">连接中…</span></div>
<div id="log"></div>
<script>
const log=document.getElementById('log'),st=document.getElementById('st');
function esc(s){return s.replace(/&/g,'&amp;').replace(/</g,'&lt;');}
function add(e){const d=document.createElement('div');d.className='msg '+e.role;
 const think=e.text.startsWith('💭');
 if(think){d.classList.add('think');d.textContent=e.text.slice(2);}
 else d.textContent=e.text;
 log.appendChild(d);window.scrollTo(0,document.body.scrollHeight);}
const es=new EventSource('/events');
es.onopen=()=>st.textContent='已连接';
es.onerror=()=>st.textContent='断线,重连中…';
es.onmessage=m=>{try{add(JSON.parse(m.data))}catch{}};
fetch('/history').then(r=>r.json()).then(ev=>{for(const e of ev)add(e);});
</script></body></html>`;

const server = http.createServer((req, res) => {
  if (req.url === '/history') {
    const evs = [];
    extractEvents(target, e => evs.push(e));
    res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(evs.slice(-200)));
  } else if (req.url === '/events') {
    res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', connection: 'keep-alive' });
    res.write(':ok\n\n');
    clients.add(res);
    req.on('close', () => clients.delete(res));
  } else {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(HTML);
  }
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`只读实时视图: http://127.0.0.1:${PORT}`);
  console.log(`会话文件: ${target}`);
});
