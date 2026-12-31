const express = require("express");
const path = require("path");
const fs = require("fs");
const { createAccessControl } = require("./access-control");
const { calendarRevision, writeReadonlySnapshot } = require("./readonly-calendar-preload");
const {
  applyCalendarStatePatch,
  prepareFullWrite,
  sameSourceVersion
} = require("./bills-data-integrity");

const { cleanCalendarNotes } = require("./calendar-note-cleanup");

const app = express();
const DATA_DIR = process.env.BILLS_DATA_DIR || path.join(__dirname, "data");
const household = require("./household").create(DATA_DIR);
const access = createAccessControl(process.env, household);
const pushAlerts = require("./mobile-push").create(DATA_DIR,process.env,undefined,household.active);
const CHECKMARK_FILE = path.join(DATA_DIR, "checkmarks.json");
const BILLS_FILE = path.join(DATA_DIR, "bills.json");

// Retired assistant routes and assets cannot invoke providers or expose the chat UI.
app.use((req, res, next) => {
  if (/^\/api\/assistant(?:\/|$)/.test(req.path) ||
      /^\/assistant(?:\.html|-(?:api|ui|ai-bridge|review|calendar-consistency)\.js)?$/.test(req.path)) {
    res.setHeader("Cache-Control", "no-store");
    return res.status(410).json({ error: "Ask BillsOS has been removed" });
  }
  next();
});

// Only browser assets are served; repository internals and raw data are private.
app.use((req, res, next) => {
  const file = req.path;
  if (/^\/(?:data|history|backups?|test|scripts|node_modules|docs|ios)(?:\/|$)/i.test(file) ||
      /(?:^|\/)\./.test(file) || /\.(?:json|jsonl|env|log|bak|sql|md|enc)$/i.test(file) ||
      /^\/(?:server|retirement|household|bank-ledger|bank-plaid|calendar-alerts|mobile-push|mobile-api|calendar-suggestion-manager|mobile-workspace|planning-workspace|mobile-history|mobile-widget|payment-plan-migration|liability-manager|credit-card-manager|access-control|assistant-api|bills-data-integrity|calendar-note-cleanup|calendar-adjustment-recovery|html-hotfix-loader|[^/]*-preload)\.js$/i.test(file)) {
    res.setHeader("Cache-Control", "no-store");
    return res.status(404).end();
  }
  next();
});
app.disable("x-powered-by");
app.use((req, res, next) => {
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Referrer-Policy", "same-origin");
  res.setHeader("X-Frame-Options", "DENY");
  next();
});

app.use(express.urlencoded({ extended: false }));
app.use(express.json({ limit: "2mb" }));

function escapeHtml(value) {
  return String(value || "").replace(/[&<>"']/g, character => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  })[character]);
}

function ensureDataDir() {
  fs.mkdirSync(DATA_DIR, { recursive: true });
}

function readJsonFile(filePath, fallback) {
  try {
    ensureDataDir();
    if (!fs.existsSync(filePath)) return fallback;
    const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : fallback;
  } catch (_err) {
    return fallback;
  }
}

function writeJsonFile(filePath, payload) {
  ensureDataDir();
  const tmp = filePath + ".tmp";
  fs.writeFileSync(tmp, JSON.stringify(payload, null, 2));
  fs.renameSync(tmp, filePath);
  return payload;
}

function readCheckmarks() {
  const parsed = readJsonFile(CHECKMARK_FILE, { completed: {}, updatedAt: null });
  return require('./mobile-api').completionSnapshot(readBillsData(), parsed);
}

function writeCheckmarks(completed, changes) {
  const clean = { ...readCheckmarks().completed };
  Object.keys(completed || {}).forEach(key => {
    if (completed[key]) clean[key] = 1;
  });
  Object.keys(changes || {}).forEach(key => { clean[key] = changes[key] ? 1 : 0; });
  const current = readBillsData();
  const saved = writeBillsData(require('./mobile-api').applyWebCompletion(current, clean, readCheckmarks().completed));
  writeReadonlySnapshot(saved);
  // Retain the legacy export for older readers, while both apps use calendar state.
  writeJsonFile(CHECKMARK_FILE, { completed: clean, updatedAt: new Date().toISOString() });
  return readCheckmarks();
}

function normalizeBillsData(input) {
  const src = input && typeof input === "object" && !Array.isArray(input) ? input : {};
  return {
    bills: Array.isArray(src.bills) ? src.bills : [],
    oneTimeEvents: Array.isArray(src.oneTimeEvents) ? src.oneTimeEvents : [],
    income: Array.isArray(src.income) ? src.income : [],
    paymentSplits: Array.isArray(src.paymentSplits) ? src.paymentSplits : [],
    revision: calendarRevision(src),
    updatedAt: src.updatedAt || null
  };
}

function readBillsData() {
  return normalizeBillsData(readJsonFile(BILLS_FILE, { bills: [], oneTimeEvents: [], income: [], updatedAt: null }));
}

function writeBillsData(data) {
  const clean = normalizeBillsData(data);
  cleanCalendarNotes(clean);
  clean.updatedAt = new Date().toISOString();
  archiveBillsData();
  const before = readBillsData();
  const saved = writeJsonFile(BILLS_FILE, clean);
  try { pushAlerts.changed(before,saved,readJsonFile(CHECKMARK_FILE,{}).completed || {}); }
  catch { console.warn('Calendar alert skipped after save.'); }
  return saved;
}

function archiveBillsData() {
  try {
    if (!fs.existsSync(BILLS_FILE)) return;
    const historyDir = path.join(DATA_DIR, "history");
    fs.mkdirSync(historyDir, { recursive: true });
    const stamp = new Date().toISOString().replace(/[:.]/g, "-");
    fs.copyFileSync(BILLS_FILE, path.join(historyDir, `bills-${stamp}.json`));
    const history = fs.readdirSync(historyDir)
      .filter(name => /^bills-.*\.json$/.test(name))
      .sort();
    history.slice(0, Math.max(0, history.length - 200)).forEach(name => {
      fs.unlinkSync(path.join(historyDir, name));
    });
  } catch (_err) {
    // A failed safety copy must not make the primary atomic save fail.
  }
}

function accessMarkup(session) {
  const safeSession = JSON.stringify({ authenticated: true, role: session.role, sharedMember: !!session.memberId, username: session.username, viewOnly: session.role === "viewer" });
  return `<script>window.BillsOSSession=${safeSession};document.documentElement.setAttribute("data-billsos-role",window.BillsOSSession.role);</script>\n<script defer src="/access-control-ui.js?v=20260827owner-viewer1"></script>`;
}

function injectAccessMarkup(html, session) {
  if (typeof html !== "string" || !session || html.includes("/access-control-ui.js")) return html;
  return html.replace("</head>", `${accessMarkup(session)}\n</head>`);
}

function generatedDashboardHtml(session) {
  const generatedPath = path.join(__dirname, "generated-v5.html");
  let html = fs.readFileSync(generatedPath, "utf8");

  html = html.replace(
    "</style></head>",
    ".moveBtn{position:absolute;right:5px;bottom:5px;display:inline-grid;place-items:center;width:12px;height:12px;padding:0;border:1px solid rgba(0,0,0,.08);background:rgba(255,255,255,.68);border-radius:999px;font-size:8px;line-height:1;font-weight:900;color:inherit;opacity:.35;vertical-align:middle}.moveBtn:hover{opacity:1;background:rgba(255,255,255,.95)}.ev{position:relative;display:flex;align-items:flex-start;gap:6px;padding:6px 18px 22px 7px;min-height:48px;font-size:11px;line-height:1.06}.ev span{min-width:0;flex:1 1 auto;word-break:break-word;overflow-wrap:anywhere}.day{min-height:180px}.tag{display:block;font-size:9px;color:var(--mut);font-weight:800;margin-top:1px;line-height:1.05}.month-shell{display:grid;grid-template-columns:minmax(0,1fr) 12px var(--drawer-w,260px);gap:14px;align-items:start;margin-top:14px}.resizeHandle{display:flex;align-self:stretch;justify-content:center;cursor:col-resize;user-select:none;touch-action:none;min-height:100%}.resizeHandle::before{content:'';width:2px;border-radius:999px;background:rgba(31,58,61,.14);transition:background .15s ease,opacity .15s ease}.resizeHandle:hover::before,.resizeHandle.dragging::before{background:rgba(31,58,61,.42)}.grid{display:flex;gap:14px;align-items:flex-start;margin:12px 0}.grid>.card:first-child{flex:1 1 0;min-width:0}.grid>.card:last-child{flex:0 0 34%;min-width:320px}.hero{display:flex;justify-content:space-between;gap:14px;padding:18px}.card{padding:14px}.card h2,.calPanel h2{margin:0 0 8px;font-size:22px;letter-spacing:-.03em}.kpis{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:8px}.kpi{background:#f7f8f4;border:1px solid rgba(220,224,218,.86);border-radius:16px;padding:10px 11px}.kpi span{display:block;font-size:10px;color:var(--mut);text-transform:uppercase;letter-spacing:.09em;font-weight:900}.kpi b{display:block;margin-top:4px;font-size:18px;line-height:1}.next{display:grid;gap:6px}.next div{display:flex;justify-content:space-between;gap:10px;border-top:1px solid rgba(20,35,55,.08);padding-top:8px}.next div:first-child{border-top:0;padding-top:0}.tabs{display:flex;gap:7px;flex-wrap:wrap;margin:10px 0 12px}.drawer{position:sticky;top:12px;background:rgba(255,253,248,.98);border:1px solid rgba(31,58,61,.18);border-radius:22px;padding:16px;box-shadow:0 18px 42px rgba(55,43,31,.12)}.drawer .eyebrow{font-size:10px;letter-spacing:.2em;color:var(--primary);margin-bottom:8px}.drawer h3{margin:0 0 4px;font-size:20px;letter-spacing:-.03em}.drawer .sub{margin:0 0 12px;font-size:12px;color:var(--mut)}.detailList{display:grid;gap:8px}.detailItem{display:grid;grid-template-columns:auto auto minmax(0,1fr) auto;gap:8px;align-items:start;padding:10px 11px;border:1px solid rgba(220,224,218,.86);border-radius:14px;background:#f7f8f4}.detailItem .detailMain{min-width:0}.detailItem .dir{font-size:12px;font-weight:900;line-height:1;min-width:14px;text-align:center;padding-top:1px}.detailItem .dir.in{color:var(--green)}.detailItem .dir.out{color:var(--outflow)}.detailItem .name{font-size:12px;font-weight:700;line-height:1.3}.detailItem .amt{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11px;white-space:nowrap;justify-self:end}.detailItem input{width:14px;height:14px;margin-top:2px}.detailEmpty{border:1px dashed rgba(220,224,218,.92);border-radius:14px;padding:14px;color:var(--mut);font-size:13px;line-height:1.5;background:#fff}.sheet{position:fixed;inset:0;background:rgba(20,24,28,.38);display:none;align-items:flex-end;justify-content:center;padding:16px;z-index:20}.sheet.on{display:flex}.sheetCard{width:min(460px,100%);background:var(--card);border:1px solid var(--line);border-radius:22px;padding:16px;box-shadow:0 22px 70px rgba(0,0,0,.22)}.sheetCard h3{margin:0 0 4px;font-size:22px}.sheetCard p{margin:0 0 12px;color:var(--mut)}.sheetGrid{display:grid;gap:8px}.sheetGrid button,.sheetGrid input{width:100%;border:1px solid var(--line);background:#fff;border-radius:14px;padding:12px;text-align:left;font-weight:900;color:var(--ink);font:inherit}.sheetGrid button.primary{background:var(--primary);color:#fff}.sheetGrid button.warn{color:var(--outflow)}.sheetGrid button.undo{background:#f7f8f4}@media(max-width:900px){.grid{display:grid;grid-template-columns:1fr}.grid>.card:first-child,.grid>.card:last-child{flex:none;min-width:0}.month-shell{grid-template-columns:1fr}.resizeHandle{display:none}.drawer{position:static}}</style></head>"
  );

  html = html.replaceAll(
    "grid-template-columns:repeat(5,minmax(0,1fr))",
    "grid-template-columns:repeat(6,minmax(0,1fr))"
  );
  html = html.replace(
    '<div class="kpi"><span>Ending</span><b id="kend">—</b></div><div class="kpi"><span>Open</span><b id="kopen">—</b></div>',
    '<div class="kpi"><span>Ending</span><b id="kend">—</b></div><div class="kpi"><span>Projected sweep</span><b id="ksweep">—</b></div><div class="kpi"><span>Open</span><b id="kopen">—</b></div>'
  );

  html = html.replace(
    "<div id=\"mount\"><div class=\"card\">Loading generated data...</div></div></div>",
    "<div class=\"month-shell\"><div id=\"mount\"><div class=\"card\">Loading generated data...</div></div><div class=\"resizeHandle\" id=\"resizeHandle\" aria-label=\"Resize calendar\" title=\"Drag to resize\"></div><aside class=\"drawer\" id=\"detailDrawer\"><div class=\"eyebrow\">Day details</div><h3 id=\"detailTitle\">Select a day</h3><p class=\"sub\" id=\"detailSub\">Click any day to see its bills and balances.</p><div id=\"detailContent\" class=\"detailEmpty\">The right-hand panel will show a clearer summary for the selected day.</div></aside></div></div>"
  );

  html = html.replace(
    "function esc(s){return String(s||'').replace(/[&<>\"]/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','\"':'&quot;'}[c]})}function saveAttention(){localStorage.setItem('billsos-attention-collapsed-v1',attentionCollapsed?'1':'0')}function rowKey(e){return (e.originalDate||e.date)+'|'+e.name+'|'+e.amount}function itemKey(e){return e.originalKey||rowKey(e)}function todayIso(offset){var d=new Date();d.setDate(d.getDate()+(offset||0));return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')}function saveAdjust(){localStorage.setItem('billsos-pay-adjust-v1',JSON.stringify(adjust))}function saveDone(){localStorage.setItem('billsos-generated-done-v5',JSON.stringify(done))}function rememberUndo(k){lastUndo={key:k,adjust:adjust[k]?Object.assign({},adjust[k]):null,done:!!done[k]}}function undoLast(){if(!lastUndo)return;if(lastUndo.adjust)adjust[lastUndo.key]=lastUndo.adjust;else delete adjust[lastUndo.key];if(lastUndo.done)done[lastUndo.key]=1;else delete done[lastUndo.key];saveAdjust();saveDone();closeSheet();render(lastData);lastUndo=null}function loadDrawerWidth(){var saved=Number(localStorage.getItem('billsos-drawer-width-v1')||260);return isFinite(saved)?Math.max(220,Math.min(560,saved)):260}function applyDrawerWidth(n){var v=Math.max(220,Math.min(560,Number(n)||260));document.documentElement.style.setProperty('--drawer-w',v+'px');localStorage.setItem('billsos-drawer-width-v1',String(v));return v}function initResize(){var handle=document.getElementById('resizeHandle');if(!handle||handle.dataset.bound)return;handle.dataset.bound='1';var startX=0,startW=0;var onMove=function(ev){if(!resizeState)return;var dx=ev.clientX-startX;applyDrawerWidth(startW-dx)};var onUp=function(){if(!resizeState)return;resizeState=false;handle.classList.remove('dragging');window.removeEventListener('pointermove',onMove);window.removeEventListener('pointerup',onUp)};handle.addEventListener('pointerdown',function(ev){if(window.innerWidth<=900)return;resizeState=true;handle.classList.add('dragging');startX=ev.clientX;startW=Number(getComputedStyle(document.documentElement).getPropertyValue('--drawer-w'))||260;handle.setPointerCapture&&handle.setPointerCapture(ev.pointerId);window.addEventListener('pointermove',onMove);window.addEventListener('pointerup',onUp)})}applyDrawerWidth(loadDrawerWidth())"
  );

  html = html.replace(
    "function render(data){var model=chain(data),",
    "function render(data){lastData=data;var model=chain(data),"
  );

  html = html.replace(
    "currentRows=rows;rows.forEach(function(r){(by[r.day]||(by[r.day]=[])).push(r)});var openRows=rows.filter(function(x){return x.amount<0&&!done[id(x)]});",
    "currentRows=rows;eventMap={};rows.forEach(function(r){eventMap[itemKey(r)]=r;(by[r.day]||(by[r.day]=[])).push(r)});var openRows=rows.filter(function(x){return x.amount<0&&!done[itemKey(x)]});"
  );

  html = html.replace(
    "var openRows=rows.filter(function(x){return x.amount<0&&!done[itemKey(x)]});",
    "var openRows=rows.filter(function(x){return x.amount<0&&!done[itemKey(x)]}),projectedSweep=rows.filter(function(x){return x.amount<0&&/sweep/i.test(x.name)}).reduce(function(s,x){return s+Math.abs(x.amount)},0);"
  );
  html = html.replace(
    "kend.textContent=money(cur.end);kopen.textContent=openRows.length;",
    "kend.textContent=money(cur.end);ksweep.textContent=money(projectedSweep);kopen.textContent=openRows.length;"
  );

  html = html.replace(
    "var eid=id(e),ck=done[eid]?' checked':'';return '<label class=\"ev '+e.cls+(done[eid]?' done':'')+'\"><input type=\"checkbox\" data-id=\"'+esc(eid)+'\"'+ck+'><span>'+esc(e.name)+'</span><b>'+money(Math.abs(e.amount))+'</b></label>'",
    "var eid=itemKey(e),ck=done[eid]?' checked':'',tag=e.adjusted?'<small class=\"tag\">'+(done[eid]?'Paid':'Moved')+' from '+e.originalDate.slice(5)+'</small>':'';return '<label class=\"ev '+e.cls+(done[eid]?' done':'')+'\"><input type=\"checkbox\" data-id=\"'+esc(eid)+'\"'+ck+'><span>'+esc(e.name)+tag+'</span>'+(e.amount<0?'<button class=\"moveBtn\" type=\"button\" data-key=\"'+esc(eid)+'\">⋯</button>':'')+'</label>'"
  );

  html = html.replace(
    "localStorage.setItem('billsos-generated-done-v5',JSON.stringify(done));render(data)}})}",
    "saveDone();render(data)}});document.querySelectorAll('.moveBtn').forEach(function(btn){btn.onclick=function(ev){ev.preventDefault();ev.stopPropagation();openSheet(this.dataset.key)}});initResize();var detailDrawer=document.getElementById('detailDrawer'),detailTitle=document.getElementById('detailTitle'),detailSub=document.getElementById('detailSub'),detailContent=document.getElementById('detailContent');function openDay(day,ev){if(!day||day.classList.contains('blank'))return;if(ev&&ev.target&&ev.target.closest('input,button'))return;var numberEl=day.querySelector('.topline b'),dayNum=Number(numberEl&&numberEl.textContent);if(!dayNum||!detailTitle||!detailSub||!detailContent)return;selectedDayKey=val+'-'+String(dayNum).padStart(2,'0');var startEl=day.querySelector('.topline span:last-child b'),endEl=day.querySelector('.endline b');detailTitle.textContent=def[2]+' · Day '+String(dayNum).padStart(2,'0');detailSub.textContent='Starting '+(startEl?startEl.textContent:'—')+' · Ending '+(endEl?endEl.textContent:'—');detailContent.className='detailList';detailContent.innerHTML=(by[dayNum]||[]).map(function(e){var eid=itemKey(e),dir=e.amount>0?'+':'−',dirCls=e.amount>0?'in':'out';return \"<div class=\\\"detailItem\\\" data-detail-id=\\\"\"+esc(eid)+\"\\\"><div class=\\\"dir \"+dirCls+\"\\\">\"+dir+\"</div><div class=\\\"detailMain\\\"><div class=\\\"name\\\">\"+esc(e.name)+\"</div></div><div class=\\\"amt\\\">\"+money(Math.abs(e.amount))+\"</div></div>\"}).join(\"\")||\"<div class=\\\"detailEmpty\\\">No items on this day.</div>\";document.querySelectorAll('.day.selected').forEach(function(x){x.classList.remove('selected')});day.classList.add('selected')}var dayEls=Array.prototype.slice.call(document.querySelectorAll('.day:not(.blank)'));dayEls.forEach(function(day){day.onclick=function(ev){openDay(day,ev)}});var today=todayIso(),defaultDayKey=selectedDayKey&&selectedDayKey.slice(0,7)===val?selectedDayKey:(today.slice(0,7)===val?today:null);if(defaultDayKey){var defaultDayNum=Number(defaultDayKey.slice(8)),defaultDay=dayEls.find(function(day){var n=day.querySelector('.topline b');return Number(n&&n.textContent)===defaultDayNum});openDay(defaultDay,null)}else{detailTitle.textContent='Select a day';detailSub.textContent='Click any day to see its bills and balances.';detailContent.className='detailEmpty';detailContent.textContent='The right-hand panel will show a clearer summary for the selected day.'}}"
  );

  html = html.replace(
    "initResize();var detailDrawer=",
    "initResize();var monthKey=Y+'-'+String(m).padStart(2,'0');var detailDrawer="
  );
  html = html.replace("selectedDayKey=val+'-'", "selectedDayKey=monthKey+'-'");
  html = html.replace("selectedDayKey.slice(0,7)===val", "selectedDayKey.slice(0,7)===monthKey");
  html = html.replace("today.slice(0,7)===val", "today.slice(0,7)===monthKey");

  html = html.replace(
    "function tabs(){",
    "function monthNum(){var found=M.find(function(x){return x[0]===active});return found?found[1]:7}function setAdjustedDate(k,date,paid){var e=eventMap[k],month=Y+'-'+String(monthNum()).padStart(2,'0');if(!e||!date)return;if(String(date).slice(0,7)!==month){if(sheetMeta)sheetMeta.textContent='Choose a date in the visible month.';return}rememberUndo(k);adjust[k]={date:date,originalDate:e.originalDate||e.date,status:paid?'paid':'moved',updatedAt:new Date().toISOString()};if(paid)done[k]=1;saveAdjust();saveDone();closeSheet();render(lastData)}function openSheet(k){selectedKey=k;var e=eventMap[k];if(!e)return;if(sheetTitle)sheetTitle.textContent=e.name;if(sheetMeta)sheetMeta.textContent=money(Math.abs(e.amount))+' · Due '+(e.originalDate||e.date).slice(5)+(e.adjusted?' · Now '+e.date.slice(5):'');if(moveDate)moveDate.value=e.date;if(paySheet)paySheet.classList.add('on')}function closeSheet(){if(paySheet)paySheet.classList.remove('on');selectedKey=null}var paidToday=document.getElementById('paidToday'),paidYesterday=document.getElementById('paidYesterday'),moveChosen=document.getElementById('moveChosen'),clearMove=document.getElementById('clearMove'),undoMove=document.getElementById('undoMove'),closeSheetBtn=document.getElementById('closeSheet'),paySheet=document.getElementById('paySheet'),sheetTitle=document.getElementById('sheetTitle'),sheetMeta=document.getElementById('sheetMeta'),moveDate=document.getElementById('moveDate');if(paidToday)paidToday.onclick=function(){setAdjustedDate(selectedKey,todayIso(0),true)};if(paidYesterday)paidYesterday.onclick=function(){setAdjustedDate(selectedKey,todayIso(-1),true)};if(moveChosen)moveChosen.onclick=function(){setAdjustedDate(selectedKey,moveDate&&moveDate.value,false)};if(clearMove)clearMove.onclick=function(){if(selectedKey){rememberUndo(selectedKey);adjust[selectedKey]={deleted:true,updatedAt:new Date().toISOString()};delete done[selectedKey];saveAdjust();saveDone();closeSheet();render(lastData)}};if(undoMove)undoMove.onclick=undoLast;if(closeSheetBtn)closeSheetBtn.onclick=closeSheet;if(paySheet)paySheet.onclick=function(e){if(e.target===paySheet)closeSheet()};function tabs(){"
  );

  html = html.replace(
    "done=JSON.parse(localStorage.getItem('billsos-generated-done-v5')||'{}')||{};var r=await fetch",
    "done=JSON.parse(localStorage.getItem('billsos-generated-done-v5')||'{}')||{};adjust=JSON.parse(localStorage.getItem('billsos-pay-adjust-v1')||'{}')||{};var r=await fetch"
  );

  return injectAccessMarkup(html, session);
}

function loginPage(error = "") {
  return `
<!doctype html>
<html lang="en">
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Sign in · Spareday</title>
<script>try{var mode=localStorage.getItem('billsos-theme-v2');document.documentElement.dataset.billsosTheme=mode==='light'||mode==='dark'?mode:(matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light')}catch(_){}</script>
<link rel="stylesheet" href="/interactions.css?v=20261211design">
<style>
    @import url('https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&family=Newsreader:opsz,wght@6..72,400;6..72,500&display=swap');
    :root { --login-canvas:#f7faf9; --login-tint:#e3f2ec; --login-panel:#fff; --login-ink:#1a2233; --login-muted:#54655f; --login-edge:#c4d4cf; --login-accent:#045e4d; --login-on-accent:#fff; --login-error:#a8381c; }
    html[data-billsos-theme="dark"] { color-scheme:dark; --login-canvas:#09131f; --login-tint:#063b36; --login-panel:#142b34; --login-ink:#f4faf6; --login-muted:#b9d0cb; --login-edge:#476369; --login-accent:#6ee3b8; --login-on-accent:#09131f; --login-error:#ff9b79; }
    body { margin: 0; font-family: "Inter", system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: linear-gradient(145deg,var(--login-canvas),var(--login-tint)); color: var(--login-ink); min-height: 100dvh; display: grid; place-items: center; letter-spacing: -.008em; }
    .card { box-sizing: border-box; width: min(92vw, 432px); margin-block: 16px; background: var(--login-panel); border: 1px solid var(--login-edge); border-radius: 16px; padding: 24px; }
    h1 { margin: 0 0 6px; font-family: "Newsreader", "Iowan Old Style", Georgia, serif; font-size: 30px; font-weight: 500; letter-spacing: -.025em; }
    p { margin: 0 0 16px; color: var(--login-muted); }
    label { display: block; margin: 12px 0 8px; color: var(--login-muted); font-size: 14px; font-weight: 600; }
    input { width: 100%; box-sizing: border-box; min-height: var(--spareday-touch-target); padding: 12px; font-size: 16px; font-family: inherit; }
    button { width: 100%; min-height: var(--spareday-touch-target); margin-top: 20px; padding: 12px; border: 0; border-radius: var(--spareday-field-radius); background: var(--login-accent); color: var(--login-on-accent); font-family: inherit; font-size: 15px; font-weight: 600; line-height: 1.4; cursor: pointer; }
    button:focus-visible { outline-color: var(--login-accent) !important; }
    .error { margin: 12px 0 0; color: var(--login-error); font-size: 14px; }
</style>
</head>
<body class="login-screen">
<form class="card" method="POST" action="/login">
<h1>Spareday</h1>
<p>See what’s due and what’s left.</p>
<label for="login-username">Username</label>
<input id="login-username" name="username" autocomplete="username" required>
<label for="login-password">Password</label>
<input id="login-password" name="password" type="password" autocomplete="current-password" required>
<button type="submit">Sign in</button>
    ${error ? `<p class="error" role="alert">${escapeHtml(error)}</p>` : ""}
</form>
</body>
</html>
`;
}

function setupRequiredPage() {
  return `<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>Spareday setup required</title><style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0f172a;color:#fff;font-family:system-ui,sans-serif}.card{width:min(92vw,520px);padding:24px;border:1px solid #334155;border-radius:18px;background:#111827}h1{margin-top:0}p,li{color:#cbd5e1;line-height:1.5}code{color:#bae6fd}</style></head><body><main class="card"><h1>Spareday setup required</h1><p>Access is locked until the missing Railway variables are configured:</p><ul>${access.missing.map(name => `<li><code>${escapeHtml(name)}</code></li>`).join("")}</ul><p>No credentials are stored in the app.</p></main></body></html>`;
}

// Public handoff contains no bank result, identity, token or session state.
// Only the signed-in phone can verify its stored Plaid session via /api/bank/link/finish.
app.get('/bank-link/complete', (req,res) => {
  const returnURI = req.query.platform === 'mac' ? 'billsos-mac://bank-link-complete' : 'billsos://bank-link-complete';
  res.setHeader('Cache-Control','no-store');
  res.setHeader('Referrer-Policy','no-referrer');
  res.setHeader('Content-Security-Policy',"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
  res.type('html').send(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Return to Spareday</title><style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:linear-gradient(135deg,#0b1525,#073d38);color:#f3f6f8;font-family:system-ui,sans-serif}main{margin:24px;padding:28px;max-width:420px;border:1px solid #527372;border-radius:24px;background:#ffffff0d}h1{font-size:28px}p{line-height:1.6;color:#c6d8da}a{display:block;padding:15px;background:#ff926b;border-radius:14px;color:#14232a;text-align:center;text-decoration:none;font-weight:700}</style></head><body><main><h1>Return to Spareday</h1><p>The bank connection step has ended. Spareday will check whether an account was connected.</p><a href="${returnURI}">Open Spareday</a><p>Open the Spending tab to finish. If the button does not open the app, switch back to Spareday. You can close this tab.</p></main></body></html>`);
});

app.get("/interactions.css", (_req, res) => res.sendFile(path.join(__dirname, "interactions.css")));

app.get("/login", (req, res) => {
  if (!access.ready) return res.status(503).send(setupRequiredPage());
  if (access.sessionFromRequest(req)) return res.redirect("/");
  res.send(loginPage());
});

household.registerJoin(app,access);
app.post("/login", async (req, res) => {
  const { username, password } = req.body;
  if (!access.ready) return res.status(503).send(setupRequiredPage());
  let account = access.authenticate(username, password);
  if (!account) {
    try { account = await household.authenticate(username,password); }
    catch { return res.status(503).send(loginPage("Please try again later.")); }
  }
  if (account) {
    res.setHeader("Set-Cookie", `${access.COOKIE_NAME}=${encodeURIComponent(access.createSession(account))}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=${access.SESSION_MAX_AGE_SECONDS}`);
    return res.redirect("/");
  }
  res.status(401).send(loginPage("Invalid username or password."));
});

function logout(_req, res) {
  pushAlerts.logout(_req);
  res.setHeader("Set-Cookie", `${access.COOKIE_NAME}=; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=0`);
  res.redirect("/login");
}
app.get("/logout", logout);
app.post("/logout", logout);

const widgetDependencies = {
  active:household.active,
  readStore:()=>readJsonFile(path.join(DATA_DIR,'widget-links.json'),{links:[]}),
  writeStore:data=>writeJsonFile(path.join(DATA_DIR,'widget-links.json'),data),
  readBills:readBillsData, readCompleted:()=>readCheckmarks().completed,
  credential:()=>require('node:crypto').createHash('sha256').update(JSON.stringify([access.owner.password,process.env.BILLS_SESSION_SECRET||process.env.SESSION_SECRET||''])).digest('hex')
};
require('./mobile-widget').registerPublic(app,widgetDependencies);

app.get("/api/session", (req, res) => {
  res.setHeader("Cache-Control", "no-store");
  const session = access.sessionFromRequest(req);
  if (!access.ready) return res.status(503).json({ authenticated: false, setupRequired: true, missing: access.missing });
  if (!session) return res.status(401).json({ authenticated: false, setupRequired: false });
  res.json({ authenticated: true, role: session.role, sharedMember: !!session.memberId, username: session.username, viewOnly: session.role === "viewer" });
});

app.use((req, res, next) => {
  if (!access.ready) {
    if (req.path.startsWith("/api/")) return res.status(503).json({ error: "BillsOS setup required", setupRequired: true, missing: access.missing });
    return res.status(503).send(setupRequiredPage());
  }
  const session = access.sessionFromRequest(req);
  if (!session) {
    if (req.path.startsWith("/api/")) return res.status(401).json({ error: "Authentication required" });
    return res.redirect("/login");
  }
  req.billsosSession = session;
  require('./mobile-history').actor.run(session.username,next);
});

app.use((req, res, next) => {
  const decision = access.requestAccessDecision(req.billsosSession, req.method, req.path);
  if (decision.allowed) return next();
  res.status(decision.status).json({ error: decision.error, role: req.billsosSession && req.billsosSession.role, viewOnly: true });
});

// Keep archived snapshots on disk, but do not serve the retired spending pipeline.
app.use((req, res, next) => {
  if (/^\/(?:bill-payments-balance|savings-account-balance)\.(?:json|js)$/.test(req.path) ||
      /^\/spending(?:\/|$)/.test(req.path) ||
      /^\/finances-refresh(?:\/|$)/.test(req.path) ||
      /^\/api\/(?:spending|finances-refresh)(?:\/|$)/.test(req.path) ||
      /^\/(?:live-finances-preload|spending-(?:route-preload|assistant|runway|history|data-stamp|classification-rules|category-emoji|category-overrides|transaction-recategorize))\.js$/.test(req.path)) {
    res.setHeader("Cache-Control", "no-store");
    return res.status(410).json({ error: "This feature is no longer available" });
  }
  next();
});

function readTrackerStore(name,key) {
  const file=path.join(DATA_DIR,name+'.json');
  if(!fs.existsSync(file))return {revision:0,[key]:[]};
  const saved=JSON.parse(fs.readFileSync(file,'utf8'));
  if(!saved||!Array.isArray(saved[key]))throw new Error('Tracker data could not be read. No changes were saved.');
  return saved;
}
function syncFixedPaymentPlans(move=null) {
  return require('./payment-plan-migration').migratePaymentPlans({
    convertStrata:true,
    onReview:status=>console.info("Fixed plan review: "+status),
    readCards:()=>readTrackerStore('credit-cards','cards'),
    readLiabilities:()=>readTrackerStore('liabilities','items'),
    readBills:readBillsData,
    writeCards:data=>writeJsonFile(path.join(DATA_DIR,'credit-cards.json'),data),
    writeLiabilities:data=>writeJsonFile(path.join(DATA_DIR,'liabilities.json'),data)
  },undefined,move);
}
try { syncFixedPaymentPlans(); } catch (_err) { console.error('Payment plan migration could not complete; original tracker data is retained.'); }
household.register(app,access);
pushAlerts.register(app);
require('./mobile-widget').registerOwner(app,widgetDependencies);
require('./bank-plaid').register(app,{directory:DATA_DIR,onDeposit:pushAlerts.deposit,
  writeMatchedAmount:(item,cents)=>{
    const next=require('./bank-plaid').updateMatchedAmount(readBillsData(),readCheckmarks().completed,item,cents);
    writeReadonlySnapshot(writeBillsData(next));
  },
  writeAdjustment:(t,name,undo)=>{
    const next=require('./bank-plaid').adjustCalendar(readBillsData(),readCheckmarks().completed,t,name,undo);
    writeReadonlySnapshot(writeBillsData(next));
  },
  calendarSnapshot:(omit=[])=>{
    const data=readBillsData();
    if(omit.length)data.oneTimeEvents=data.oneTimeEvents.filter(e=>!omit.includes(e.id));
    return require('./mobile-api').snapshot(data,readCheckmarks().completed);
  }
});
const collectRetirement=require('./retirement').register(app,{directory:path.join(DATA_DIR,'retirement')});
function updateRetirement(){
  const hour=Number(new Intl.DateTimeFormat('en-US',{timeZone:'America/New_York',hour:'2-digit',hourCycle:'h23'}).format(new Date()));
  if(!access.ready||hour<8)return;
  collectRetirement(()=>{
    const member=household.currentMemberId();
    return ['owner:'+access.owner.username,...(member?['member:'+member]:[])];
  }).catch(()=>console.warn('Investment snapshot unavailable. Will retry next hour.'));
}
setInterval(updateRetirement,3600000).unref();
setTimeout(updateRetirement,30000).unref();
require('./planning-workspace').register(app, {
  readBills:readBillsData, readCompleted:()=>readCheckmarks().completed,
  readPlanning:()=>readTrackerStore('planning','pockets'),
  writePlanning:data=>writeJsonFile(path.join(DATA_DIR,'planning.json'),data),
  readCards:()=>readTrackerStore('credit-cards','cards'),
  readLiabilities:()=>readTrackerStore('liabilities','items')
});
require('./mobile-workspace').register(app, {
  readBills:readBillsData, readCompleted:()=>readCheckmarks().completed,
  writeBills:data=>{const saved=writeBillsData(data);writeReadonlySnapshot(saved);return saved;}
});
require('./mobile-api').register(app, {
  readBills:readBillsData, readCompleted:()=>readCheckmarks().completed,
  writeBills:data=>{const saved=writeBillsData(data);writeReadonlySnapshot(saved);return saved;}
});
require('./credit-card-manager').register(app, {
  movePlan:syncFixedPaymentPlans,
  readPlanning:()=>readTrackerStore('planning','pockets'),
  readLiabilities:()=>readTrackerStore('liabilities','items'),
  readStore:()=>{syncFixedPaymentPlans();return readTrackerStore('credit-cards','cards');},
  writeStore:data=>writeJsonFile(path.join(DATA_DIR,'credit-cards.json'),data),
  readBills:readBillsData,
  readCompleted:()=>readCheckmarks().completed,
  writeBills:data=>{const saved=writeBillsData(prepareFullWrite(readBillsData(),data));writeReadonlySnapshot(saved);return saved;}
});
require('./calendar-suggestion-manager').register(app, {
  readBills:readBillsData,
  readCompleted:()=>readCheckmarks().completed,
  writeBills:data=>{const saved=writeBillsData(data);writeReadonlySnapshot(saved);return saved;}
});
require('./liability-manager').register(app, {
  readPlanning:()=>readTrackerStore('planning','pockets'),
  readStore:()=>{syncFixedPaymentPlans();return readTrackerStore('liabilities','items');},
  writeStore:data=>writeJsonFile(path.join(DATA_DIR,'liabilities.json'),data),
  readBills:readBillsData,
  writeBills:data=>{const saved=writeBillsData(prepareFullWrite(readBillsData(),data));writeReadonlySnapshot(saved);return saved;}
});

app.get("/api/checkmarks", (_req, res) => {
  res.setHeader("Cache-Control", "no-store");
  res.json(readCheckmarks());
});

app.post("/api/checkmarks", (req, res) => {
  try {
    const {completed, changes} = req.body || {};
    if (changes != null) {
      if (typeof changes !== 'object' || Array.isArray(changes) || Object.keys(changes).length !== 1 || Object.entries(changes).some(([key,value]) => key.length > 600 || typeof value !== 'boolean')) return res.status(400).json({error:'Expected one payment status change.'});
    } else if (!completed || typeof completed !== 'object' || Array.isArray(completed)) {
      return res.status(400).json({error:'Expected payment status changes.'});
    }
    res.json(writeCheckmarks(completed, changes));
  } catch (_err) {
    res.status(500).json({ error: "Could not save checkmarks" });
  }
});

app.get("/api/bills", (_req, res) => {
  res.setHeader("Cache-Control", "no-store");
  res.json(readBillsData());
});

app.post("/api/bills", (req, res) => {
  try {
    const current = readBillsData();
    if (!sameSourceVersion(current, req.body)) {
      return res.status(409).json({
        error: "Bills data changed on another device",
        conflict: true,
        current
      });
    }
    const saved = writeBillsData(prepareFullWrite(current, req.body));
    const exported = writeReadonlySnapshot(saved);
    res.json({ ...saved, revision: exported.revision, readonlyGeneratedAt: exported.generatedAt });
  } catch (_err) {
    res.status(500).json({ error: "Could not save bills control data" });
  }
});

app.patch("/api/bills/calendar-state", (req, res) => {
  try {
    const current = readBillsData();
    // Payment flags use the change-only checkmark endpoint. Older full-state
    // browser syncs must not erase flags saved by the phone.
    const calendarState = { ...(req.body.calendarState || {}) };
    delete calendarState.completed;
    const saved = writeBillsData(applyCalendarStatePatch(current, {...req.body, calendarState}));
    const exported = writeReadonlySnapshot(saved);
    res.json({ ...saved, revision: exported.revision, readonlyGeneratedAt: exported.generatedAt });
  } catch (_err) {
    res.status(500).json({ error: "Could not save calendar state" });
  }
});


app.get("/generated", (req, res) => {
  res.setHeader("Cache-Control", "no-store");
  res.send(generatedDashboardHtml(req.billsosSession));
});

app.get("/legacy", (req, res) => {
  try {
    const indexPath = path.join(__dirname, "index.html");
    let html = fs.readFileSync(indexPath, "utf8");
    const syncScript = '<script defer src="/cloud-sync.js?v=20260626cloud2"></script>';
    if (!html.includes("/cloud-sync.js")) html = html.replace("</body>", `${syncScript}\n</body>`);
    res.setHeader("Cache-Control", "no-store");
    res.send(injectAccessMarkup(html, req.billsosSession));
  } catch (_err) {
    res.sendFile(path.join(__dirname, "index.html"));
  }
});

app.get(["/control", "/control.html"], (req, res) => {
  if (req.billsosSession.role !== "owner") return res.status(403).send("View only access cannot open Control Center.");
  try {
    const controlPath = path.join(__dirname, "control.html");
    let html = fs.readFileSync(controlPath, "utf8");
    const themeLink = '<link rel="stylesheet" href="/control-theme.css?v=20261001navy1">';
    const previewScript = '<script defer src="/control-preview.js?v=20260826transparent1"></script>';
    if (!html.includes("/control-theme.css")) html = html.replace("</head>", `${themeLink}\n</head>`);
    if (!html.includes("/control-preview.js")) html = html.replace("</body>", `${previewScript}\n</body>`);
    res.setHeader("Cache-Control", "no-store");
    res.send(injectAccessMarkup(html, req.billsosSession));
  } catch (_err) {
    res.sendFile(path.join(__dirname, "control.html"));
  }
});

app.get("/", (req, res) => {
  res.setHeader("Cache-Control", "no-store");
  res.send(generatedDashboardHtml(req.billsosSession));
});

app.get(["/generated.html", "/generated-v2.html", "/generated-v3.html", "/generated-v4.html", "/generated-v5.html", "/latest.html"], (_req, res) => {
  res.redirect(302, "/?view=calendar");
});

app.get("/index.html", (_req, res) => res.redirect(302, "/legacy"));

app.use(express.static(__dirname));

// Remove legacy import boilerplate from every recurring and occurrence note.
// Archive first, and use the normal atomic writer so unrelated calendar data is preserved.
if (fs.existsSync(BILLS_FILE)) {
  const notesData = readJsonFile(BILLS_FILE, {});
  if (cleanCalendarNotes(notesData)) writeBillsData(notesData);
}

// One-time operator recovery: snapshot payload stays in Railway, never in Git.
if (process.env.BILLS_ADJUSTMENT_RECOVERY_JSON) {
  const recoveryMarker = path.join(DATA_DIR, '.adjustments-recovered-20261029');
  if (!fs.existsSync(recoveryMarker)) {
    const seed = JSON.parse(process.env.BILLS_ADJUSTMENT_RECOVERY_JSON);
    const recovered = require('./calendar-adjustment-recovery').recoverAdjustments(readBillsData(), seed);
    const saved = writeBillsData(recovered);
    writeReadonlySnapshot(saved);
    fs.writeFileSync(recoveryMarker, JSON.stringify({ recoveredAt: new Date().toISOString(), revision: saved.revision }));
    console.log('Calendar adjustment recovery completed');
  }
}

const port = process.env.PORT || 3000;
app.listen(port, () => {
  pushAlerts.start(()=>({
    data:JSON.parse(fs.readFileSync(BILLS_FILE,'utf8')),
    legacy:readJsonFile(CHECKMARK_FILE,{}).completed || {}
  }));
  console.log(`BillsOS running on port ${port}`);
});
