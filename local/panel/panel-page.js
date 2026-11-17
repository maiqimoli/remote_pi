// panel-page.js — 页面模板
const PAGE = `<!doctype html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>Cli Token 看板</title>
<style>
body{font-family:system-ui,sans-serif;margin:0;background:#0f1115;color:#d8dce2;font-size:13px}
#bar{position:sticky;top:0;background:#161a22;padding:10px 16px;border-bottom:1px solid #232936;z-index:2}
#bar b{color:#7ab3ff}#st{float:right;color:#4fae6b}button{background:#232936;color:#d8dce2;border:1px solid #3a4356;border-radius:6px;padding:2px 10px;cursor:pointer}input{background:#0f1115;color:#d8dce2;border:1px solid #3a4356;border-radius:6px;padding:2px 8px}
#sum{padding:10px 16px 6px;color:#9fb2cc;background:#12161e;border-bottom:1px solid #232936}#sum b{color:#e8c66f}
main{padding:6px 16px 30px}
h2{font-size:15px;color:#7ab3ff;margin:18px 0 8px}.gen{font-size:11px;color:#6b7688;font-weight:normal;margin-left:8px}
table{border-collapse:collapse;width:100%;max-width:1200px}
th{color:#8a93a3;text-align:left;font-weight:normal;border-bottom:1px solid #2a3140;padding:4px 8px;font-size:12px}
td{border-bottom:1px solid #1a1f2a;padding:4px 8px;vertical-align:top}
td.t{max-width:340px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:#d8dce2;cursor:pointer}td.t:hover{color:#7ab3ff}
td.n{text-align:right;font-variant-numeric:tabular-nums;color:#a9b6c9}td.n.b{color:#e8c66f;font-weight:bold}
tr.tt td{color:#7ab3ff;border-top:2px solid #2a3140;background:#141924}
.m{color:#6b7688;font-size:11px}.err{color:#e06c75}
.card{background:#12161e;border:1px solid #232936;border-radius:10px;padding:10px 14px;margin:14px 0;max-width:1200px}
.card h3{margin:2px 0 8px;color:#7ab3ff;font-size:13.5px}
.bars{display:flex;align-items:flex-end;gap:3px;height:110px;margin-top:10px}
.bcol{flex:1;min-width:0;display:flex;flex-direction:column;align-items:center;cursor:pointer}
.bcol em{font-size:9px;color:#8ea3c0;font-style:normal;height:13px;line-height:13px;visibility:hidden;white-space:nowrap}
.bcol.mx em,.bcol.on em{visibility:visible}.bcol.mx em{color:#d8e4ff}
.bcol .bb{width:100%;max-width:24px;border-radius:3px 3px 0 0;display:flex;flex-direction:column-reverse;overflow:hidden}.bcol .bb i{display:block;width:100%}
.bcol.today span{color:#9ece6a;font-weight:600}.bcol.on .bb i{opacity:.75}
.bcol span{font-size:8px;color:#5a6478;margin-top:3px;letter-spacing:-.2px;white-space:nowrap}
.dtotal{float:right;font-size:11px;color:#8ea3c0;font-weight:400;font-style:normal;margin-left:8px}
.dinfo{font-size:11.5px;color:#7ab3ff;margin-top:8px}
.sgrid{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;margin-top:8px}
.scell{background:#12161f;border:1px solid #232936;border-radius:8px;padding:7px 8px}
.scell span{display:block;font-size:10px;color:#6b7688}
.scell b{font-size:14px;color:#d8e4ff}
.prow{display:flex;align-items:center;gap:8px;margin-top:6px;font-size:11.5px}
.prow .pn{width:72px;color:#8ea3c0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.prow .pb{flex:1;height:6px;background:#12161f;border-radius:3px;overflow:hidden}
.prow .pb i{display:block;height:100%;border-radius:3px}
.prow .pv{width:78px;text-align:right;color:#d8e4ff;white-space:nowrap}
.pre{color:#9fb2cc;font-size:12px;white-space:pre-wrap;font-family:ui-monospace,monospace}

.tsum{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;margin:8px 0 4px}
body.loading #sum{opacity:.55;pointer-events:none;transition:opacity .2s}
.tsum .big{grid-column:1/-1;display:flex;align-items:baseline;gap:4px;flex-wrap:nowrap;font-size:26px;font-weight:700;color:#7ab3ff;letter-spacing:.5px}
.tsum .big span{font-size:11.5px;color:#6b7688;font-weight:normal;letter-spacing:0}
.tsum .cell{background:#161a22;border:1px solid #232936;border-radius:10px;padding:8px 10px}
.tsum .cell b{color:#d8dce2;font-size:15px}
.tsum .cell span{display:block;font-size:10.5px;color:#6b7688;margin-top:2px}
.dsel{flex-shrink:0;margin-left:2px;appearance:none;-webkit-appearance:none;background:#161a22 url('data:image/svg+xml;utf8,%3Csvg xmlns=%22http://www.w3.org/2000/svg%22 width=%2210%22 height=%226%22%3E%3Cpath d=%22M1 1l4 4 4-4%22 stroke=%22%238ea3c0%22 stroke-width=%221.5%22 fill=%22none%22/%3E%3C/svg%3E') no-repeat right 8px center/10px;border:1px solid #2c3546;border-radius:10px;padding:2px 24px 2px 10px;font-size:21px;font-weight:600;color:#d8e4ff;color-scheme:dark;outline:none}
.tsum .big .m2{flex:1;min-width:0;display:flex;flex-direction:column;justify-content:space-between;gap:1px;align-self:stretch;padding:2px 0}
.tsum .big .m2 .a{font-size:12px;font-weight:600;color:#9fb2cc;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tsum .big .m2 .b{font-size:10.5px;font-weight:400;color:#6b7688;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.sg{padding:3px 10px;border:1px solid #232936;border-radius:8px;color:#8b93a7;font-size:12px;cursor:pointer;user-select:none}
.sg.on{background:#2a3a5e;border-color:#3f7fd6;color:#d8e4ff}
#trend{font-size:12px}
.tr-up{color:#e06c75}.tr-dn{color:#9ece6a}.tr-fl{color:#6b7688}
.mbar{display:flex;height:12px;border-radius:6px;overflow:hidden;margin:2px 0 8px}
.mbar i{display:block;height:100%}
.mleg{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:11.5px;color:#8b93a7}
.mli{display:inline-flex;align-items:center;gap:5px}
.mli em{width:8px;height:8px;border-radius:2px;display:inline-block}
.tw{overflow-x:auto;-webkit-overflow-scrolling:touch}
.chips{display:flex;gap:6px;align-items:center;margin:10px 2px 0}
.chip{background:#161a22;border:1px solid #232936;border-radius:999px;padding:3px 12px;font-size:12px;color:#6b7688;cursor:pointer;user-select:none}
.chip.on{background:#1c2a42;color:#7ab3ff;border-color:#3f7fd6}
.morebtn{color:#7ab3ff;font-size:12.5px;padding:6px 8px;cursor:pointer;user-select:none}
.card h3{cursor:pointer;user-select:none}
.card h3:after{content:'▾';float:right;color:#6b7688;transition:transform .15s}
.card.closed h3:after{transform:rotate(-90deg)}
.card.closed>*:not(h3){display:none}
.pgroup{margin:10px 0 0}
.tabs{display:flex;gap:8px;margin:8px 2px 0}
.tab{flex:1;text-align:center;padding:8px 10px;background:#161a22;border:1px solid #232936;border-radius:10px;font-size:13.5px;color:#9fb2cc;cursor:pointer;user-select:none}
.tab.on{background:#1c2740;border-color:#3f7fd6;color:#d8e4ff}
.phead{display:flex;align-items:center;gap:8px;padding:8px 10px;background:#12161e;border:1px solid #232936;border-radius:10px;cursor:pointer}
.pchip{background:#1c2230;border-radius:6px;padding:2px 10px;font-size:12.5px;color:#d8dce2;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:58%}
.pmeta{font-size:11px;color:#6b7688;white-space:nowrap}
.pgroup .caret{margin-left:auto;color:#6b7688;transition:transform .15s;transform:rotate(-90deg)}
.pgroup.showall .caret{transform:rotate(0)}
.pgroup .scard{margin:8px 0 0}
.ext{display:none}
.showall .ext{display:block}
.showall tr.ext{display:table-row}
.tw th:first-child,.tw td:first-child{position:sticky;left:0;background:#12151c;z-index:2;box-shadow:1px 0 0 #2a3140}

.mhead{display:flex;align-items:center;gap:10px;background:#161a22;border:1px solid #232936;border-left:4px solid var(--ac,#3f7fd6);border-radius:12px;padding:10px 12px;margin:16px 0 8px;cursor:pointer}
.mhead .badge{background:var(--ac,#3f7fd6);color:#fff;border-radius:8px;padding:3px 10px;font-size:12.5px;font-weight:700;white-space:nowrap}
.mhead .mstat{font-size:11.5px;color:#6b7688}
.mhead .mstat b{color:#d8dce2;font-size:13px}
.mhead .caret{margin-left:auto;color:#6b7688}
.gen-line{font-size:11px;color:#6b7688;margin:0 0 6px 2px}
.scard{background:#141924;border:1px solid #232936;border-radius:12px;padding:10px 12px;margin:8px 0}
.scard .t1{font-weight:600;color:#d8dce2;font-size:14px;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;line-height:1.4}
.scard .lgo{color:#3f7fd6;font-size:11px;margin-right:6px}
.scard .t2{margin-top:5px;font-size:11px;color:#6b7688}
.scard .t2 em{font-style:normal;background:#1c2230;border-radius:6px;padding:1px 8px;margin-right:8px}
.scard .t3{margin-top:7px;display:flex;gap:12px;font-size:11.5px;color:#9fb2cc;align-items:baseline}
.scard .t3 b{color:#7ab3ff;font-size:13.5px}

.mhead.open{border-radius:12px 12px 0 0}
.mbox{border:1px solid #232936;border-top:none;border-radius:0 0 12px 12px;padding:6px 10px 10px;margin-bottom:10px;display:none}
.mbox.open{display:block}
.mhead .caret{margin-left:auto;color:#6b7688;transition:transform .15s;transform:rotate(-90deg)}
.mhead.open .caret{transform:rotate(0)}
@media(max-width:760px){
  body{font-size:14px;padding:10px 8px;overflow-x:hidden}
  main{padding:0 0 16px}
  .mhead{margin-top:8px}
  #bar{padding:8px 12px}
  #bar button{font-size:12px;padding:4px 10px;margin-top:6px}
  #st{float:none;display:block;margin-top:4px;font-size:11px}
  #more .tw{overflow:visible}
  #more table,#more tbody{display:block}
  #more thead{display:none}
  #more tr{display:block;background:#161a22;border:1px solid #232936;border-radius:10px;margin:8px 0;padding:7px 10px}
  #more td{display:flex;justify-content:space-between;gap:12px;border:none;padding:2.5px 0;font-size:12.5px;position:static}
  #more td:before{content:attr(data-l);color:#6b7688;flex:none}
  #more td:first-child{font-weight:600;color:#d8e4ff;font-size:13px;padding-bottom:4px}
  #more td:first-child:before{display:none}
  #more tr.ext{display:none}
  #more .showall tr.ext{display:block}
  #more .morebtn{margin:4px 2px 0}
  .mbox{padding:2px 0 8px;border:none}
  .chips{flex-wrap:wrap}
  h2{font-size:14px;margin:14px 0 6px}
  .tw{margin:0 -8px;padding:0 8px}#main .tw table{min-width:620px;white-space:nowrap}
  th,td{padding:4px 6px}
  th{font-size:11.5px}td{font-size:12.5px}
  .bar{width:12px}.bars{gap:3px;height:70px}
  .card{padding:10px}
  button,.ab{padding:6px 10px;font-size:13px}
  input{max-width:170px;font-size:13px}
  td.t{max-width:210px;overflow:hidden;text-overflow:ellipsis}
}
.mpager{display:flex;align-items:center;justify-content:center;gap:10px;margin-top:6px}
.mpager span{font-size:11.5px;color:#6b7688}
.mpager .ab{padding:4px 10px;font-size:12px}
.drow{display:flex;justify-content:space-between;align-items:center;gap:8px;margin:7px 0}
.drow .dl{min-width:0}
.drow .dl b{font-size:13px;color:#d8e4ff}
.drow .dl .m{display:block;font-size:11px;color:#6b7688;margin-top:2px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.dbtns{display:flex;gap:6px;flex:none}
.dbtns .ab{padding:4px 9px;font-size:12px}
.dreg{display:flex;gap:6px;margin-top:10px}
.dreg input{flex:1;max-width:none;min-width:0}
.rstats{display:grid;grid-template-columns:repeat(2,1fr);gap:6px;margin:8px 0}
.rstats .cell{background:#12151c;border:1px solid #232936;border-radius:10px;padding:8px 10px}
.rstats .cell b{color:#d8dce2;font-size:15px}
.rstats .cell span{display:block;font-size:10.5px;color:#6b7688;margin-top:2px}
details{margin:4px 0}details summary{cursor:pointer;color:#7ab3ff;font-size:12px;user-select:none}


.cline{display:flex;justify-content:space-between;gap:10px;font-size:11px;padding:4px 2px;border-bottom:1px dashed #1e2430}
.cline .cp{color:#a9b8d0;word-break:break-all}
.cline .cs{color:#6b7688;flex-shrink:0}
.cnote{font-size:10px;color:#586274;margin-top:6px}
.dstat{font-size:11px;color:#8ea3c0;background:#12161f;border-radius:8px;padding:6px 10px;margin:8px 0}
#sgear{background:#161a22;border:1px solid #232936;color:#8ea3c0;border-radius:8px;min-width:30px;height:26px;font-size:14px;cursor:pointer;padding:0 6px;margin-left:8px;flex:0 0 auto}#sheet{position:fixed;inset:0;z-index:60;display:none}#sheet.on{display:block}.smask{position:absolute;inset:0;background:rgba(0,0,0,.55)}.spanel{position:absolute;left:0;right:0;bottom:0;max-height:76vh;overflow-y:auto;background:#12151c;border-top:1px solid #232936;border-radius:16px 16px 0 0;padding:6px 16px 18px;transform:translateY(100%);transition:transform .22s}#sheet.on .spanel{transform:translateY(0)}.shead{display:flex;align-items:center;justify-content:space-between;font-size:15px;font-weight:600;color:#d8e4ff;padding:10px 0 4px}.sbtn-x{background:none;border:none;color:#6b7688;font-size:16px;cursor:pointer}.sgroup{border-top:1px solid #1c2230;padding:10px 0}.sgroup h4{margin:0 0 8px;font-size:12px;color:#6b7688;font-weight:600}.srow{display:flex;align-items:center;justify-content:space-between;gap:12px;font-size:13px;color:#c0c8d8}.srow select{background:#161a22;border:1px solid #232936;color:#c0c8d8;border-radius:8px;padding:5px 8px;font-size:13px}.sbtn{display:block;width:100%;margin:6px 0;background:#1c2740;border:1px solid #2a3a5e;color:#d8e4ff;border-radius:9px;padding:9px;font-size:13px;cursor:pointer}.snote{font-size:12px;color:#6b7688;line-height:1.6;margin:0}.sdis{font-size:12px;color:#4a5568;margin:0}.schips{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:8px}.schip{background:#161a22;border:1px solid #232936;border-radius:999px;padding:3px 10px;font-size:12px;color:#9fb2cc}.sprrow{display:flex;justify-content:space-between;gap:10px;font-size:12px;padding:3px 0}.sprrow .pn{color:#c0c8d8;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.sprrow .pv{color:#6b7688;white-space:nowrap}.sprh{cursor:pointer;user-select:none}.sprb{display:none}.sprb.on{display:block;padding-top:4px}.sprrow{font-size:11.5px;padding:2px 0}.sbtns{display:flex;gap:8px;flex-wrap:wrap;margin:6px 0}
@media(max-width:400px){
  .tsum .big{flex-wrap:wrap;row-gap:2px;font-size:clamp(21px,6.5vw,26px)}
  .tsum .big .m2{flex:1 1 100%}
  .tsum .big .m2 .a,.tsum .big .m2 .b{white-space:normal}
}
</style></head><body>
<div id='bar'><button onclick='load()'>刷新</button><button id="sgear" title="设置">⚙</button><span id='st'></span></div>
<div class='tabs'><span class='tab on'>会话</span><span class='tab'>模型</span><span class='tab'>控制</span></div><div id='sum'>加载中…</div><main id='main'></main><main id='more' style='display:none'></main><main id='ctl' style='display:none'></main>
<script src='/client.js?v=__CLIENT_V__&t=__CLIENT_T__'></script>
<div id="sheet"><div class="smask"></div><div class="spanel"><div class="shead">设置<button id="s-x" class="sbtn-x">✕</button></div><div id="sbody"></div></div></div></body></html>`;
module.exports={PAGE:PAGE};
