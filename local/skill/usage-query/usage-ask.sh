#!/bin/bash
# usage-ask: 查 youjia hub 用量汇总(LAN 优先,域名兜底); 鉴权=?t=token
TOKF="$HOME/.pi/remote-pi/patches/.hub-token"
[ -r "$TOKF" ] || { echo "ERR: no $TOKF"; exit 1; }
TOK=$(cat "$TOKF")
URL=""
for u in http://192.168.31.201:18789 http://youjia.clawedu.xin:18789; do
  if curl -sf -m 6 -o /dev/null "$u/api/prices?t=$TOK" 2>/dev/null; then URL="$u"; break; fi
done
[ -n "$URL" ] || { echo "ERR: hub unreachable (LAN + domain)"; exit 1; }
curl -s -m 35 "$URL/api/report?t=$TOK" | node -e '
let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{
let j;try{j=JSON.parse(d)}catch(e){console.log("ERR: bad json");return}
if(!j.machines){console.log("ERR: auth or bad payload: "+d.slice(0,80));return}
const ms=j.machines;const names=Object.keys(ms);
let S=0,M=0,IN=0,OUT=0,CR=0,TT=0,COST=0;const mg={},daily={};
for(const k of names){const t=ms[k];if(!t.data)continue;
  S+=(t.data.sessions||[]).length;const x=t.data.totals||{};
  M+=x.msgs||0;IN+=x.inTok||0;OUT+=x.outTok||0;CR+=x.cacheRead||0;TT+=x.totalTok||0;COST+=x.cost||0;
  for(const[mk,v]of Object.entries(t.data.models||{})){const o=mg[mk]||(mg[mk]={n:0,total:0});o.n+=v.n;o.total+=v.total;}
  for(const[dk,v]of Object.entries(t.data.daily||{})){const o=daily[dk]||(daily[dk]={n:0,total:0});o.n+=v.msgs;o.total+=v.total;}
}
const w=n=>n>=1e8?(n/1e8).toFixed(1)+"亿":n>=1e4?(n/1e4).toFixed(1)+"万":String(n);
const dk=x=>{const p=z=>String(z).padStart(2,"0");return x.getFullYear()+"-"+p(x.getMonth()+1)+"-"+p(x.getDate())};
const today=new Date();
const td=daily[dk(today)]||{n:0,total:0};
let w7n=0,w7t=0;for(let i=0;i<7;i++){const dt=new Date(today);dt.setDate(dt.getDate()-i);const k=dk(dt);if(daily[k]){w7n+=daily[k].n;w7t+=daily[k].total;}}
const top=Object.entries(mg).sort((a,b)=>b[1].total-a[1].total).slice(0,5).map(([k,v])=>k+" "+w(v.total)+"("+v.n+"轮)").join(" · ");
console.log("机: "+names.filter(k=>ms[k].data).join(",")+" ("+names.filter(k=>ms[k].data).length+"/"+names.length+")");
console.log("合计: "+S+"会话 · "+M+"轮 · 输入"+w(IN)+" 输出"+w(OUT)+" 缓存读"+w(CR)+" 总"+w(TT)+" tokens · 记录cost $"+COST.toFixed(2));
console.log("今日 "+dk(today)+": "+td.n+"轮 · "+w(td.total)+" tokens");
console.log("近7日: "+w7n+"轮 · "+w7t+" tokens(原始)="+w(w7t)+" tokens");
console.log("Top5模型: "+top);
const r=j.relay;
console.log("relay: "+(r?"conns="+(r.conns||0)+" peers="+((r.estab||[]).length)+" health="+((r.health&&r.health.code)||"—")+" docker="+((r.docker&&r.docker.health)||"—"):"—"));
});'
