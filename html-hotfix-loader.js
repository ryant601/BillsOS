'use strict';

const fs = require('fs');
const originalReadFileSync = fs.readFileSync;

function upsertScript(html, script) {
  const match = script.match(/src="([^"]+)/);
  if (!match) return html;
  const src = match[1].split('?')[0];
  const escaped = src.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const existing = new RegExp('<script[^>]+src=["\\\']' + escaped + '[^"\\\']*["\\\'][^>]*><\\/script>', 'i');
  if (existing.test(html)) return html.replace(existing, script);
  return html.replace('</body>', script + '\n</body>');
}

// Render the shell styles with the document, before any app scripts or API calls.
const APP_STYLES = [
      ':root{--bo-bg:#f6f7f4;--bo-bg-2:#eceee8;--bo-card:#fff;--bo-inset:#f2f4ef;--bo-ink:#1a2233;--bo-muted:#5f6673;--bo-faint:#878d97;--bo-line:#dde1dc;--bo-green:#24406b;--bo-green2:#7d9fd2;--bo-soft:#e6ecf5;--bo-red:#9c3d33;--bo-shadow:0 1px 2px rgba(26,34,51,.05)}',
      'html{background:var(--bo-bg)}body.bo-app{margin:0!important;background:var(--bo-bg)!important;color:var(--bo-ink)!important;font-family:"Inter",-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif!important;letter-spacing:-.008em}',
      '.bo-sidebar{position:fixed;inset:0 auto 0 0;width:224px;z-index:80;display:flex;flex-direction:column;padding:28px 14px 18px;background:var(--bo-bg-2);border-right:1px solid var(--bo-line)}',
      '.bo-brand{display:flex;align-items:center;gap:11px;padding:0 10px 26px}.bo-brand-mark{display:grid;place-items:center;width:34px;height:34px;border-radius:9px;background:var(--bo-green);color:#fff;font-size:15px;font-weight:600;letter-spacing:-.03em}.bo-brand strong{display:block;font-family:"Newsreader","Iowan Old Style",Georgia,serif;font-size:22px;font-weight:500;letter-spacing:-.02em}.bo-brand small{display:block;margin-top:1px;color:var(--bo-muted);font-size:11px}',
      '.bo-nav{display:grid;gap:2px}.bo-nav a{display:flex;align-items:center;gap:11px;padding:10px 11px;border-radius:8px;color:var(--bo-ink);text-decoration:none;font-size:13.5px;font-weight:500;transition:background .15s ease}.bo-nav a:hover{background:rgba(26,34,51,.05)}.bo-nav a.is-active{background:#fff;color:var(--bo-ink);font-weight:600;box-shadow:0 1px 2px rgba(26,34,51,.06)}.bo-icon{width:22px;flex:0 0 22px;display:inline-grid;place-items:center;color:var(--bo-muted)}.bo-icon svg{width:20px;height:20px;display:block}.bo-nav a.is-active .bo-icon{color:var(--bo-green)}.bo-divider{height:1px;margin:13px 9px;background:var(--bo-line)}',
      '.bo-side-bottom{margin-top:auto}.bo-status{padding:13px;border:1px solid var(--bo-line);border-radius:12px;background:#fff;box-shadow:none;font-size:11px;color:var(--bo-muted);line-height:1.6}.bo-status strong{display:block;color:var(--bo-ink);font-size:12px;font-weight:600}.bo-dot{display:inline-block;width:7px;height:7px;margin-right:6px;border-radius:50%;background:#3d7a5a}.bo-copy{margin-top:20px;color:var(--bo-faint);font-size:11px}',
      'body.bo-app>.wrap{max-width:none!important;margin-left:224px!important;padding:24px 28px 44px!important}body.bo-home-active>.wrap{display:none!important}',
      '.bo-home{display:none;margin-left:224px;padding:28px 30px 44px;min-height:100vh}.bo-home.is-active{display:block}.bo-home-head{display:flex;align-items:flex-start;justify-content:space-between;gap:20px;margin-bottom:24px}.bo-home-head h1{margin:0;font-family:"Newsreader","Iowan Old Style",Georgia,serif;font-size:36px;font-weight:500;letter-spacing:-.025em}.bo-home-head p{margin:7px 0 0;color:var(--bo-muted)}.bo-month{padding:10px 14px;border:1px solid var(--bo-line);border-radius:10px;background:#fff;font-size:13px;font-weight:600}',
      '.bo-kpis{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px;margin-bottom:20px}.bo-kpi{position:relative;padding:19px;border:1px solid var(--bo-line);border-radius:14px;background:#fff;box-shadow:var(--bo-shadow)}.bo-kpi.is-clickable{cursor:pointer;transition:border-color .16s ease,box-shadow .16s ease}.bo-kpi.is-clickable:hover{border-color:rgba(36,64,107,.36);box-shadow:0 2px 8px rgba(26,34,51,.07)}.bo-kpi:focus-visible{outline:2px solid rgba(36,64,107,.5);outline-offset:2px}.bo-kpi-label{font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;color:var(--bo-muted)}.bo-kpi-value{margin-top:13px;font-size:29px;line-height:1;font-weight:600;letter-spacing:-.035em;font-variant-numeric:tabular-nums}.bo-kpi-note{margin-top:11px;color:var(--bo-muted);font-size:12px;font-weight:500}.bo-kpi-icon{position:absolute;right:18px;top:45px;display:grid;place-items:center;width:40px;height:40px;border-radius:10px;background:var(--bo-soft);color:var(--bo-green);font-size:18px}.bo-kpi-chevron{position:absolute;right:14px;top:13px;color:var(--bo-faint);font-size:14px}',
      '.bo-focus{display:flex;justify-content:space-between;align-items:center;gap:18px;margin-bottom:18px;padding:20px 22px;border:1px solid var(--bo-line);border-radius:14px;background:var(--bo-card);box-shadow:var(--bo-shadow)}.bo-focus.is-low{border-left:4px solid #ad8a3c}.bo-focus.is-negative{border-left:4px solid var(--bo-red)}.bo-focus small{display:block;color:var(--bo-muted);font-size:11px;font-weight:700;letter-spacing:.08em;text-transform:uppercase}.bo-focus strong{display:block;margin-top:5px;font-size:24px;font-weight:600;line-height:1.2}.bo-focus p{margin:6px 0 0;color:var(--bo-muted);font-size:13px}.bo-focus a{flex:none;padding:10px 13px;border-radius:9px;background:var(--bo-green);color:#fff;font-size:12px;font-weight:700;text-decoration:none}.bo-focus a:focus-visible,.bo-week-day:focus-visible{outline:2px solid var(--bo-green2);outline-offset:2px}.bo-week-head{display:flex;justify-content:space-between;align-items:baseline;gap:12px;margin:0 0 9px}.bo-week-head h2{margin:0;font-family:"Newsreader","Iowan Old Style",Georgia,serif;font-size:20px;font-weight:500}.bo-week-head span{color:var(--bo-muted);font-size:12px}.bo-week{display:grid;grid-template-columns:repeat(7,minmax(0,1fr));gap:7px;margin-bottom:20px}.bo-week-day{min-width:0;min-height:91px;padding:11px 9px;border:1px solid var(--bo-line);border-radius:10px;background:var(--bo-card);color:var(--bo-ink);text-decoration:none}.bo-week-day.is-low{background:#faf6ea;border-color:#d1be8d}.bo-week-day.is-negative{background:#f8ece9;border-color:#d8aaa4}.bo-week-day b,.bo-week-day span,.bo-week-day em{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.bo-week-day b{font-size:12px}.bo-week-day span{margin-top:8px;font-size:12px;font-weight:650}.bo-week-day em{margin-top:4px;color:var(--bo-muted);font-size:11px;font-style:normal}.bo-week-day.is-low span{color:#80601f}.bo-week-day.is-negative span{color:var(--bo-red)}.bo-attention-list{display:grid;gap:8px}.bo-attention-link{display:flex;justify-content:space-between;gap:8px;padding:10px;border:1px solid var(--bo-line);border-radius:9px;color:var(--bo-ink);text-decoration:none;font-size:12px}.bo-attention-link span{color:var(--bo-muted)}',
      '.bo-outlook-card{padding:17px 18px}.bo-outlook-values{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:6px;margin-top:12px}.bo-outlook-month{min-width:0;padding:8px 3px;border:1px solid var(--bo-line);border-radius:9px;background:var(--bo-inset);color:var(--bo-ink);font:inherit;text-align:center;cursor:pointer}.bo-outlook-month:hover{border-color:rgba(36,64,107,.36);background:var(--bo-soft)}.bo-outlook-month:focus-visible{outline:2px solid rgba(36,64,107,.5);outline-offset:1px}.bo-outlook-month span{display:block;color:var(--bo-muted);font-size:9px;font-weight:600;text-transform:uppercase;letter-spacing:.06em}.bo-outlook-month strong{display:block;margin-top:5px;overflow:visible;font-size:13px;font-weight:600;letter-spacing:-.02em;font-variant-numeric:tabular-nums;white-space:nowrap;text-overflow:clip}.bo-outlook-month.is-low strong{color:#866524}.bo-outlook-month.is-negative strong{color:var(--bo-red)}',
      '.bo-home-grid{display:grid;grid-template-columns:minmax(0,1.5fr) minmax(280px,.7fr);gap:16px}.bo-panel{padding:20px;border:1px solid var(--bo-line);border-radius:14px;background:#fff;box-shadow:var(--bo-shadow)}.bo-panel h2{margin:0 0 16px;font-family:"Newsreader","Iowan Old Style",Georgia,serif;font-size:20px;font-weight:500;letter-spacing:-.015em}.bo-upcoming{display:grid;gap:7px}.bo-upcoming-row{display:grid;grid-template-columns:92px minmax(0,1fr) auto;gap:12px;align-items:center;padding:12px;border:1px solid var(--bo-line);border-radius:10px}.bo-upcoming-row.is-complete{opacity:.7;background:var(--bo-inset)}.bo-upcoming-date{font-size:11px;font-weight:600;color:var(--bo-muted)}.bo-upcoming-main{min-width:0}.bo-upcoming-name{font-size:13px;font-weight:600}.bo-upcoming-row.is-complete .bo-upcoming-name{text-decoration:line-through}.bo-upcoming-status{display:inline-flex;margin-top:4px;padding:3px 7px;border:1px solid var(--bo-line);border-radius:6px;color:var(--bo-muted);font-size:9px;font-weight:600;letter-spacing:.04em;line-height:1}.bo-upcoming-status.is-complete{border-color:transparent;background:#e7f0ea;color:#3d7a5a}.bo-upcoming-amt{font-size:13px;font-weight:650;font-variant-numeric:tabular-nums;white-space:nowrap}.bo-empty{padding:18px;border:1px dashed var(--bo-line);border-radius:10px;color:var(--bo-muted);font-size:13px}',
      '.bo-actions{display:grid;grid-template-columns:1fr 1fr;gap:9px}.bo-action{padding:14px;border:1px solid var(--bo-line);border-radius:10px;background:#fff;color:var(--bo-ink);text-decoration:none;font-size:13px;font-weight:600}.bo-action:hover{background:var(--bo-bg-2);border-color:rgba(26,34,51,.18)}.bo-attention{margin-top:18px}.bo-attention-item{padding:13px;border-radius:10px;background:#f6e9e6;border:1px solid rgba(156,61,51,.20);color:#8a3527;font-size:12px;font-weight:600}',
      '.bo-detail-scrim{position:fixed;inset:0;z-index:110;background:rgba(26,34,51,.26);opacity:0;pointer-events:none;transition:opacity var(--panel-duration,180ms) ease-out}.bo-detail-drawer{position:fixed;top:0;right:0;bottom:0;z-index:111;width:min(440px,92vw);padding:24px;background:var(--bo-bg);border-left:1px solid var(--bo-line);box-shadow:-8px 0 32px rgba(26,34,51,.10);transform:translateX(105%);transition:transform var(--panel-duration,180ms) ease-out;overflow:auto}.bo-detail-open .bo-detail-scrim{opacity:1;pointer-events:auto}.bo-detail-open .bo-detail-drawer{transform:translateX(0)}.bo-detail-head{display:flex;justify-content:space-between;gap:16px;align-items:flex-start;padding-bottom:18px;border-bottom:1px solid var(--bo-line)}.bo-detail-head h2{margin:0;font-family:"Newsreader","Iowan Old Style",Georgia,serif;font-size:26px;font-weight:500;letter-spacing:-.02em}.bo-detail-head p{margin:6px 0 0;color:var(--bo-muted);font-size:13px}.bo-detail-close{display:grid;place-items:center;width:36px;height:36px;border:1px solid var(--bo-line);border-radius:9px;background:#fff;font-size:19px;cursor:pointer}.bo-detail-list{display:grid;gap:8px;margin-top:18px}.bo-detail-row{display:grid;grid-template-columns:74px minmax(0,1fr) auto;gap:12px;align-items:center;padding:13px;border:1px solid var(--bo-line);border-radius:11px;background:#fff}.bo-detail-date{font-size:11px;font-weight:600;color:var(--bo-muted)}.bo-detail-name{font-size:13px;font-weight:600}.bo-detail-meta{margin-top:3px;color:var(--bo-faint);font-size:10px}.bo-detail-amount{font-size:13px;font-weight:650;font-variant-numeric:tabular-nums}.bo-detail-breakdown{display:grid;gap:10px;margin-top:18px}.bo-detail-breakdown-row{display:flex;justify-content:space-between;gap:16px;padding:12px 0;border-bottom:1px solid var(--bo-line);font-size:13px}.bo-detail-breakdown-row strong{font-size:14px;font-variant-numeric:tabular-nums}.bo-detail-action{display:block;margin-top:18px;padding:12px 15px;border-radius:10px;background:var(--bo-green);color:#fff;text-align:center;text-decoration:none;font-size:13px;font-weight:600}',
      'body.bo-app .top{display:none!important}body.bo-app>.wrap>.banner{display:none!important}body.bo-app .hero,body.bo-app .month-panel,body.bo-app .card{border-color:var(--bo-line)!important;background:#fff!important;box-shadow:var(--bo-shadow)!important}',
      'body.bo-app .btn.primary{background:var(--bo-green)!important;border-color:transparent!important;color:#fff!important}body.bo-app input,body.bo-app select,body.bo-app textarea{border-color:var(--bo-line)!important}',
      '#boMenu{display:none;position:fixed;left:12px;top:12px;z-index:100;width:40px;height:40px;border:1px solid var(--bo-line);border-radius:10px;background:#fff;box-shadow:var(--bo-shadow);font-size:18px;padding:0;cursor:pointer}#boMenu svg{display:block;width:20px;height:20px}#boMenu .bo-menu-label{display:none}#boScrim{display:none}',
      'body.bo-calendar .billsos-app-shell{display:block!important}body.bo-calendar .billsos-sidebar,body.bo-calendar #billsosSidebarToggle,body.bo-calendar .billsos-sidebar-scrim{display:none!important}body.bo-calendar .billsos-main{padding:16px 0 42px!important}',
      '@media(min-width:761px){body.bo-calendar .bo-sidebar{width:min(84vw,290px);padding-top:72px;transform:translateX(-105%);transition:transform var(--panel-duration,180ms) ease-out;box-shadow:8px 0 32px rgba(26,34,51,.12)}body.bo-calendar.bo-open .bo-sidebar{transform:translateX(0)}body.bo-calendar #boMenu{display:grid;place-items:center}body.bo-calendar.bo-open #boScrim{display:block;position:fixed;inset:0;z-index:70;background:rgba(26,34,51,.28)}body.bo-calendar>.wrap,body.bo-calendar .billsos-main>.wrap{margin-left:0!important;max-width:none!important;padding:18px 20px 44px 64px!important}}',
      '@media(max-width:1050px){.bo-kpis{grid-template-columns:repeat(2,minmax(0,1fr))}.bo-outlook-card{grid-column:1/-1}.bo-home-grid{grid-template-columns:1fr}}',
      '@media(max-width:1050px){.bo-week{grid-template-columns:repeat(4,minmax(0,1fr))}}',
      '@media(max-width:760px){.bo-focus{align-items:flex-start;flex-direction:column}.bo-week{grid-template-columns:repeat(2,minmax(0,1fr))}.bo-week-day{min-height:76px}}',
      '@media(max-width:760px){body.bo-app>.wrap{margin-left:0!important;padding:8px 10px 30px!important}.bo-home{margin-left:0;padding:8px 12px 30px}body.bo-app #creditCards,body.bo-app #liabilities,body.bo-app #billsReports{padding-top:8px}.bo-menu-bar{position:sticky;top:0;z-index:100;display:flex;align-items:center;padding:calc(8px + env(safe-area-inset-top, 0px)) max(10px, env(safe-area-inset-right, 0px)) 6px max(10px, env(safe-area-inset-left, 0px));background:var(--bo-bg)}.bo-sidebar{width:min(84vw,290px);padding-top:calc(70px + env(safe-area-inset-top, 0px));transform:translateX(-105%);transition:transform var(--panel-duration,180ms) ease-out}.bo-open .bo-sidebar{transform:translateX(0)}#boMenu{position:static;display:inline-flex;align-items:center;justify-content:center;gap:8px;width:auto;min-width:44px;height:44px;padding:0 12px;color:var(--bo-ink);font:600 13px system-ui,sans-serif}#boMenu .bo-menu-label{display:inline}.bo-open #boScrim{display:block;position:fixed;inset:0;z-index:70;background:rgba(26,34,51,.28)}.bo-kpis{grid-template-columns:1fr}.bo-outlook-values{grid-template-columns:repeat(2,minmax(0,1fr))}.bo-home-head{display:block}.bo-month{display:inline-block;margin-top:14px}.bo-actions{grid-template-columns:1fr}.bo-upcoming-row{grid-template-columns:72px minmax(0,1fr) auto}.bo-detail-drawer{top:auto;height:min(78vh,680px);width:auto;left:0;border-left:0;border-top:1px solid var(--bo-line);border-radius:18px 18px 0 0;transform:translateY(105%)}.bo-detail-open .bo-detail-drawer{transform:translateY(0)}}'
    ].join('');

const appUi = String.raw`<script id="billsosAppUi">
(function(){
  'use strict';
  if(window.__billsosAppUi)return;
  window.__billsosAppUi=true;

  var DONE_KEY='billsos-generated-done-v5',AMOUNT_KEY='billsos-amount-adjust-v1',DATE_KEY='billsos-pay-adjust-v1',RULE_ID='__billsos_system_rules__';
  var homeState={data:null,upcoming:[],metrics:{start:0,income:0,outflow:0,end:0}};
  function money(value){return Number(value||0).toLocaleString('en-US',{style:'currency',currency:'USD',maximumFractionDigits:0})}
  function esc(value){return String(value==null?'':value).replace(/[&<>"]/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]})}
  function text(node){return String(node&&node.textContent||'').trim()}
  function num(node){var raw=text(node).replace(/[^0-9.-]/g,'');return Number(raw||0)}
  function greeting(){var h=new Date().getHours();return h<12?'Good morning':h<18?'Good afternoon':'Good evening'}
  function addFont(){if(document.getElementById('boFont'))return;var l=document.createElement('link');l.id='boFont';l.rel='stylesheet';l.href='https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=Newsreader:opsz,wght@6..72,400;6..72,500;6..72,600&display=swap';document.head.appendChild(l)}

  function addStyles(){
    if(document.getElementById('boStyles'))return;
    var s=document.createElement('style');s.id='boStyles';s.textContent=${JSON.stringify(APP_STYLES)};document.head.appendChild(s)
  }

  function installAppearance(){
    var key='billsos-theme-v2',button=document.createElement('button');button.id='boAppearance';button.type='button';
    function apply(value){var dark=value!=='light';document.documentElement.setAttribute('data-billsos-theme',dark?'dark':'light');button.innerHTML='<span aria-hidden="true">'+(dark?'☀':'☾')+'</span><span>'+(dark?'Light appearance':'Midnight appearance')+'</span><span aria-hidden="true">↗</span>';button.setAttribute('aria-label',dark?'Switch to light appearance':'Switch to midnight appearance');}
    function read(){try{return localStorage.getItem(key)||'dark'}catch(_){return 'dark'}}
    button.onclick=function(){var next=read()==='light'?'dark':'light';try{localStorage.setItem(key,next)}catch(_){}apply(next)};
    var host=document.querySelector('.bo-side-bottom');if(host&&!document.getElementById('boAppearance'))host.prepend(button);apply(read());
    window.addEventListener('storage',function(e){if(e.key===key)apply(e.newValue||'dark')});
  }

  function navigationIcon(name){
    var shapes={
      home:'<path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1Z"/>',
      calendar:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v4m10-4v4M3 11h18m-14 4h2m6 0h2m-10 3h2"/>',
      cards:'<rect x="2" y="5" width="20" height="14" rx="3"/><path d="M2 10h20m-15 5h4m5 0h1"/>',
      bonus:'<rect x="3" y="8" width="18" height="4" rx="1"/><path d="M5 12v9h14v-9M12 8v13m0-13H8a3 3 0 1 1 3-3Zm0 0h4a3 3 0 1 0-3-3Z"/>',
      section:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
      liabilities:'<path d="M12 3v18m-6 0h12M4 7h16M6 7l-4 7h8Zm12 0-4 7h8Z"/>',
      reports:'<path d="M4 3v18h17M9 16v-5m5 5V6m5 10V9"/>',
      planning:'<path d="M20 3C10 3 3 8 3 14a7 7 0 0 0 7 7c7 0 10-9 10-18ZM6 18l9-9"/>',
      control:'<path d="M4 7h16M4 17h16"/><circle cx="9" cy="7" r="3"/><circle cx="15" cy="17" r="3"/>',
      bills:'<path d="M6 3h12v18l-3-2-3 2-3-2-3 2Zm3 4h6m-6 4h6m-6 4h3"/>',
      income:'<path d="M12 3v12m-4-4 4 4 4-4M4 14v6a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-6"/>'
    };
    return '<svg data-bo-icon="'+name+'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" focusable="false" aria-hidden="true">'+(shapes[name]||shapes.section)+'</svg>';
  }
  function link(icon,label,href,active,section){return '<a href="'+href+'" target="_self"'+(active?' class="is-active" aria-current="page"':'')+(section?' data-bo-section="'+section+'"':'')+'><span class="bo-icon" aria-hidden="true">'+navigationIcon(icon)+'</span><span>'+label+'</span></a>'}
  function controlSection(){var section=location.hash.slice(1)||'bills';return ['bills','oneTime','income','funding'].indexOf(section)>=0?section:'bills'}
  function syncSidebarActive(section){document.querySelectorAll('.bo-nav [data-bo-section]').forEach(function(item){item.classList.toggle('is-active',item.getAttribute('data-bo-section')==='control')})}
  window.BillsOSSyncSidebarActive=syncSidebarActive;
  function installSidebar(){
    if(document.getElementById('boSidebar'))return;
    var path=location.pathname,view=new URLSearchParams(location.search).get('view')||'home',control=path.indexOf('/control')===0,legacy=path.indexOf('/legacy')===0,dashboard=!control&&!legacy;
    document.body.classList.toggle('bo-calendar', dashboard && view==='calendar');
    var section=controlSection();
    var a=document.createElement('aside');a.id='boSidebar';a.className='bo-sidebar';
    a.innerHTML='<div class="bo-brand"><div class="bo-brand-mark">S</div><div><strong>Spareday</strong><small>Cash flow planner</small></div></div><nav class="bo-nav" aria-label="Spareday">'+link('home','Home','/',dashboard&&view!=='calendar'&&view!=='reports'&&view!=='credit-cards'&&view!=='liabilities'&&view!=='bonus')+link('calendar','Calendar','/?view=calendar',dashboard&&view==='calendar')+link('cards','Credit Cards','/?view=credit-cards',dashboard&&view==='credit-cards')+link('bonus','Bonus Sandbox','/?view=bonus',dashboard&&view==='bonus')+link('liabilities','Liabilities','/?view=liabilities',dashboard&&view==='liabilities')+link('reports','Reports','/?view=reports',dashboard&&view==='reports')+link('planning','Your plan','/planning.html',false)+link('control','Control Center','/control#bills',control,'control')+'</nav><div class="bo-side-bottom"></div>';
    document.body.appendChild(a);
    var m=document.createElement('button');m.id='boMenu';m.type='button';m.setAttribute('aria-label','Open navigation');m.setAttribute('aria-expanded','false');m.setAttribute('aria-controls','boSidebar');m.innerHTML='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M4 6h16M4 12h16M4 18h16"/></svg><span class="bo-menu-label">Menu</span>';var menuBar=document.createElement('div');menuBar.className='bo-menu-bar';menuBar.appendChild(m);document.body.prepend(menuBar);var q=document.createElement('div');q.id='boScrim';document.body.appendChild(q);
    var compact=window.matchMedia("(max-width: 760px)");
    function isDrawer(){return compact.matches || document.body.classList.contains('bo-calendar')}
    function setNavOpen(open){
      var restoreFocus=!open && a.contains(document.activeElement) && isDrawer();
      a.inert=isDrawer() && !open;
      document.body.classList.toggle('bo-open',open);
      m.setAttribute('aria-expanded',open?'true':'false');
      m.setAttribute('aria-label',open?'Close navigation':'Open navigation');
      m.querySelector('.bo-menu-label').textContent=open?'Close':'Menu';
      m.querySelector('path').setAttribute('d',open?'M6 6l12 12M18 6L6 18':'M4 6h16M4 12h16M4 18h16');
      if(open && isDrawer())(a.querySelector('[aria-current="page"]')||a.querySelector('nav a')).focus();
      if(restoreFocus)m.focus();
    }
    setNavOpen(false);
    compact.addEventListener('change',function(){setNavOpen(false)});
    window.addEventListener('hashchange',function(){setNavOpen(false)});
    m.onclick=function(){setNavOpen(!document.body.classList.contains('bo-open'))};
    q.onclick=function(){setNavOpen(false)};
    document.addEventListener('keydown',function(e){
      if(!document.body.classList.contains('bo-open') || !isDrawer())return;
      if(e.key==='Escape'){e.preventDefault();setNavOpen(false);m.focus();return}
      if(e.key!=='Tab')return;
      var links=a.querySelectorAll('a[href],button:not(:disabled)');
      var first=links[0],last=links[links.length-1];
      if(e.shiftKey && document.activeElement===first){e.preventDefault();m.focus()}
      else if(e.shiftKey && document.activeElement===m){e.preventDefault();last.focus()}
      else if(!e.shiftKey && document.activeElement===last){e.preventDefault();m.focus()}
      else if(!e.shiftKey && document.activeElement===m){e.preventDefault();first.focus()}
    });
  }

  function readStore(key){try{var raw=localStorage.getItem(key);if(raw===null)return null;var value=JSON.parse(raw);return value&&typeof value==='object'&&!Array.isArray(value)?value:{}}catch(e){return {}}}
  function readCalendarState(data){try{var row=(data.oneTimeEvents||[]).find(function(x){return x&&x.id===RULE_ID}),rules=JSON.parse(row&&row.notes||'{}')||{},state=rules.calendarState&&typeof rules.calendarState==='object'?rules.calendarState:rules;return{completed:state.completed||{},amountAdjustments:state.amountAdjustments||{},dateAdjustments:state.dateAdjustments||{}}}catch(e){return{completed:{},amountAdjustments:{},dateAdjustments:{}}}}
  function stateMap(data,key,name){var local=readStore(key);return local===null?(readCalendarState(data)[name]||{}):local}
  function rowKey(row){return String(row.iso||row.date||'')+'|'+row.name+'|'+row.amount}
  function isoDate(date){return date.getFullYear()+'-'+String(date.getMonth()+1).padStart(2,'0')+'-'+String(date.getDate()).padStart(2,'0')}
  function upcomingBills(data){
    var now=new Date(),today=new Date(now.getFullYear(),now.getMonth(),now.getDate()),end=new Date(today);end.setDate(end.getDate()+14);var engine=window.BillsOSCashflow,rows=[],billsById={},oneTimeById={};
    (data.bills||[]).forEach(function(bill){if(bill&&bill.id)billsById[bill.id]=bill});
    (data.oneTimeEvents||[]).forEach(function(item){if(item&&item.id&&!/^__billsos_/.test(String(item.id)))oneTimeById[item.id]=item});
var months=[[today.getFullYear(),today.getMonth()+1],[end.getFullYear(),end.getMonth()+1]].filter(function(value,index,all){return all.findIndex(function(other){return other[0]===value[0]&&other[1]===value[1]})===index});
    if(engine&&typeof engine.rowsForMonth==='function'){
      months.forEach(function(value){rows=rows.concat(engine.rowsForMonth(data,value[1],0,value[0])||[])})
    }else{
      months.forEach(function(value){(data.bills||[]).filter(function(b){return b&&b.active!==false&&Number(b.dueDay)>0}).forEach(function(b){var year=value[0],month=value[1],day=Math.min(Number(b.dueDay),new Date(year,month,0).getDate()),date=new Date(year,month-1,day);rows.push({iso:isoDate(date),name:b.name||'Bill',amount:-Math.abs(Number(b.amount||0)),sourceId:b.id||''})})})
    }
    var completed=stateMap(data,DONE_KEY,'completed'),amounts=stateMap(data,AMOUNT_KEY,'amountAdjustments'),dates=stateMap(data,DATE_KEY,'dateAdjustments');
    return rows.filter(function(row){if(!row||row.amount>=0)return false;if(billsById[row.sourceId])return true;var item=oneTimeById[row.sourceId];if(!item)return false;var kind=String(item.type||'').toLowerCase(),category=String(item.category||'').toLowerCase(),name=String(item.name||row.name||'').toLowerCase();return !/income|transfer|funding|correction|reconciliation|balance-opening/.test(kind+' '+category)&&!/fund spending account|balance adjustment|balance reconciliation/.test(name)}).map(function(row){var key=rowKey(row),amountEdit=amounts[key],dateEdit=dates[key],dateValue=dateEdit&&/^20\d{2}-\d{2}-\d{2}$/.test(String(dateEdit.date||''))?dateEdit.date:row.iso,date=new Date(dateValue+'T00:00:00'),item=billsById[row.sourceId]||oneTimeById[row.sourceId]||{},amount=amountEdit&&Number.isFinite(Number(amountEdit.amount))?Math.abs(Number(amountEdit.amount)):Math.abs(Number(row.amount||0));return{date:date,diff:Math.round((date-today)/86400000),name:row.name||item.name||'Bill',amount:amount,auto:!!(item.autoPay||item.autopay||item.payMethod==='auto'||item.paymentMethod==='autopay'),completed:!!completed[key],key:key}}).filter(function(row){return row.diff>=0&&row.diff<=14}).sort(function(a,b){return a.date-b.date||Number(a.completed)-Number(b.completed)||a.name.localeCompare(b.name)})
  }
  function upcomingLabel(x){return x.diff===0?'Today':x.diff===1?'Tomorrow':x.date.toLocaleDateString([], {month:'short',day:'numeric'})}
  function upcomingRow(x,detail){var status=x.completed?'Completed':'Due',meta=status+' · '+(x.auto?'Autopay':'Manual');if(detail)return '<div class="bo-detail-row'+(x.completed?' is-complete':'')+'"><div class="bo-detail-date">'+upcomingLabel(x)+'</div><div><div class="bo-detail-name">'+esc(x.name)+'</div><div class="bo-detail-meta">'+meta+'</div></div><div class="bo-detail-amount">'+money(x.amount)+'</div></div>';return '<div class="bo-upcoming-row'+(x.completed?' is-complete':'')+'"><div class="bo-upcoming-date">'+upcomingLabel(x)+'</div><div class="bo-upcoming-main"><div class="bo-upcoming-name">'+esc(x.name)+'</div><span class="bo-upcoming-status'+(x.completed?' is-complete':'')+'">'+status+'</span></div><div class="bo-upcoming-amt">'+money(x.amount)+'</div></div>'}

  function calendarMonthEnd(year,month){var panel=document.querySelector('.month-panel[data-year="'+year+'"][data-month="'+month+'"]');if(!panel)return null;var stored=Number(panel.dataset.monthEnding);if(Number.isFinite(stored))return stored;var days=Array.from(panel.querySelectorAll('.calendar-day[data-day],.day[data-day]')).sort(function(a,b){return Number(a.dataset.day||0)-Number(b.dataset.day||0)});for(var i=days.length-1;i>=0;i--){var ending=days[i].querySelector('.calendar-day-ending b,.eod b,.endline b');if(ending){var value=num(ending);if(Number.isFinite(value))return value}}return null}
  function remainingMonthEnds(){var now=new Date(),year=now.getFullYear(),months=[];for(var month=now.getMonth()+1;month<=12;month++)months.push({year:year,month:month,label:new Date(year,month-1,1).toLocaleString([], {month:'long'}),shortLabel:new Date(year,month-1,1).toLocaleString([], {month:'short'}),end:calendarMonthEnd(year,month)});return months}
  function relatedMonthCalendarEnd(){var now=new Date();return calendarMonthEnd(now.getFullYear(),now.getMonth()+1)}
  function readCalendarMetrics(){var calendarEnd=relatedMonthCalendarEnd();return {start:num(document.querySelector('#kstart')),income:num(document.querySelector('#kin')),outflow:num(document.querySelector('#kout')),end:calendarEnd==null?num(document.querySelector('#kend')):calendarEnd}}

  function homeCalendarDays(){
    return Array.from(document.querySelectorAll('#mount .calendar-day[data-date]')).map(function(node){
      var ending=node.querySelector('.calendar-day-ending b'),value=ending&&num(ending);
      return ending&&Number.isFinite(value)?{date:node.dataset.date,ending:value,items:Array.from(node.querySelectorAll('.ev')).map(function(ev){return text(ev.querySelector('.billsosCardName,.nm'))}).filter(Boolean)}:null
    }).filter(Boolean).sort(function(a,b){return a.date.localeCompare(b.date)})
  }
  function homeFloor(){try{var raw=localStorage.getItem('billsos-recommendation-floor-v2'),value=raw==null||raw===''?950:Number(raw);return Number.isFinite(value)&&value>=0&&value<=2000?value:950}catch(e){return 950}}
  function homeDate(date){return new Date(date+'T12:00:00').toLocaleDateString([], {month:'short',day:'numeric'})}
  function calendarLink(date,suggestions){return '/?view=calendar&focus='+encodeURIComponent(date)+(suggestions?'&section=suggestions':'')}
  function renderHomeCalendar(){
    var focus=document.getElementById('boFocus'),week=document.getElementById('boWeek'),attention=document.getElementById('boAttention');if(!focus||!week||!attention)return;
    var all=homeCalendarDays(),today=isoDate(new Date()),future=all.filter(function(day){return day.date>=today}).slice(0,120);
    if(!future.length){focus.innerHTML='<div><small>Cash flow focus</small><strong>Calendar is loading</strong><p>Projected dates will appear here when ready.</p></div>';week.innerHTML='';attention.className='bo-empty';attention.textContent='Calendar projections are loading.';return}
    var floor=homeFloor(),risks=future.filter(function(day){return day.ending<floor}),next=risks[0],near=future.slice(0,30),lowest=near.reduce(function(best,day){return !best||day.ending<best.ending?day:best},null),featured=next||lowest;
    focus.className='bo-focus'+(featured.ending<0?' is-negative':featured.ending<floor?' is-low':'');
    focus.innerHTML='<div><small>'+(next?'Next day below '+money(floor):'Lowest projected day · next 30 days')+'</small><strong>'+homeDate(featured.date)+' · '+money(featured.ending)+'</strong><p>'+(next?'Review this date and compare the calendar suggestions.':'No days below '+money(floor)+' in the next 120 days.')+'</p></div><a href="'+calendarLink(featured.date,!!next)+'">'+(next?'Review options':'View day')+' →</a>';
    week.innerHTML=future.slice(0,7).map(function(day){var when=new Date(day.date+'T12:00:00'),label=when.toLocaleDateString([],{weekday:'short'})+' '+when.getDate(),item=day.items[0]||'No transactions',more=day.items.length>1?' +'+(day.items.length-1):'';return '<a class="bo-week-day'+(day.ending<0?' is-negative':day.ending<floor?' is-low':'')+'" href="'+calendarLink(day.date,false)+'" aria-label="'+esc(homeDate(day.date)+' projected ending '+money(day.ending)+', '+day.items.length+' transactions')+'"><b>'+label+'</b><span>'+money(day.ending)+'</span><em>'+esc(item)+more+'</em></a>'}).join('');
    var ahead=risks.filter(function(day){return day.date>future[Math.min(6,future.length-1)].date&&day.date!==featured.date}),seen={};ahead=ahead.filter(function(day){var month=day.date.slice(0,7);if(seen[month])return false;seen[month]=true;return true}).slice(0,2);
    attention.className=ahead.length?'bo-attention-list':'bo-empty';attention.innerHTML=ahead.length?ahead.map(function(day){return '<a class="bo-attention-link" href="'+calendarLink(day.date,true)+'"><b>'+homeDate(day.date)+'</b><span>Projected '+money(day.ending)+' →</span></a>'}).join(''):'No additional low days in the next 120 days.'
  }
  function focusCalendarDate(){
    var params=new URLSearchParams(location.search),date=params.get('focus');if(params.get('view')!=='calendar'||!/^20\d{2}-\d{2}-\d{2}$/.test(date||''))return;
    var attempts=0;function jump(){var day=Array.from(document.querySelectorAll('#mount .calendar-day[data-date]')).find(function(node){return node.dataset.date===date});if(!day){if(++attempts<80)setTimeout(jump,150);return}var panel=day.closest('.month-panel'),button=panel&&document.getElementById('btn-'+panel.id.replace(/^panel-/,''));if(button)button.click();var week=day.closest('.calendar-week');if(week&&window.BillsOSCalendarList)window.BillsOSCalendarList.setExpanded(week,true,true);var currentMonth=isoDate(new Date()).slice(0,7),currentPanel=document.querySelector('.month-panel[data-year=\"'+currentMonth.slice(0,4)+'\"][data-month=\"'+Number(currentMonth.slice(5))+'\"]'),ahead=currentPanel&&currentPanel.querySelector('.risk-ahead .risk-option')&&currentPanel.querySelector('.risk-ahead'),target=params.get('section')==='suggestions'&&((date.slice(0,7)!==currentMonth&&ahead)||panel&&panel.querySelector('.risk-recommendations'))||day;if(target===ahead&&currentPanel){var aheadButton=document.getElementById('btn-'+currentPanel.id.replace(/^panel-/,''));if(aheadButton)aheadButton.click()}
      // The deep link is a one-time jump. Later reloads use the selected month.
      var url = new URL(location.href);
      url.searchParams.delete('focus');
      if (url.searchParams.get('section') === 'suggestions') url.searchParams.delete('section');
      history.replaceState(history.state, '', url);
      requestAnimationFrame(function(){target.scrollIntoView({behavior:'smooth',block:'center'})})
    }jump()
  }
  function installDetailDrawer(){
    if(document.getElementById('boDetailDrawer'))return;
    var scrim=document.createElement('div');scrim.id='boDetailScrim';scrim.className='bo-detail-scrim';
    var drawer=document.createElement('aside');drawer.id='boDetailDrawer';drawer.className='bo-detail-drawer';drawer.inert=true;drawer.setAttribute('role','dialog');drawer.setAttribute('aria-modal','true');drawer.setAttribute('aria-labelledby','boDetailTitle');drawer.innerHTML='<div class="bo-detail-head"><div><h2 id="boDetailTitle">Details</h2><p id="boDetailSubtitle"></p></div><button class="bo-detail-close" id="boDetailClose" type="button" aria-label="Close details">×</button></div><div id="boDetailContent"></div>';
    document.body.appendChild(scrim);document.body.appendChild(drawer);
    function close(){
      if(drawer.inert)return;
      document.body.classList.remove('bo-detail-open');
      drawer.inert=true;
      var trigger=document.querySelector('[data-bo-detail="'+drawer.dataset.source+'"]');
      if(trigger)trigger.focus();
    }
    scrim.onclick=close;
    document.getElementById('boDetailClose').onclick=close;
    drawer.addEventListener('keydown',function(e){
      if(e.key==='Escape'){e.preventDefault();close();return}
      if(e.key!=='Tab')return;
      var controls=drawer.querySelectorAll('button:not(:disabled),a[href]');
      var first=controls[0],last=controls[controls.length-1];
      if(e.shiftKey && document.activeElement===first){e.preventDefault();last.focus()}
      else if(!e.shiftKey && document.activeElement===last){e.preventDefault();first.focus()}
    });
  }

  function openDetail(kind){
    var drawer=document.getElementById('boDetailDrawer'),title=document.getElementById('boDetailTitle'),sub=document.getElementById('boDetailSubtitle'),content=document.getElementById('boDetailContent');if(!drawer||!title||!content)return;
    var data=homeState.data||{},c=homeState.metrics||{},upcoming=homeState.upcoming||[];
    if(kind==='upcoming'){
      title.textContent='Upcoming bills';sub.textContent='Bills and calendar status for the next 14 days';
      content.innerHTML='<div class="bo-detail-list">'+(upcoming.length?upcoming.map(function(x){return upcomingRow(x,true)}).join(''):'<div class="bo-empty">No bills are due in the next 14 days.</div>')+'</div><a class="bo-detail-action" href="/?view=calendar">Open calendar</a>';
    } else if(kind==='income'){
      var income=(data.income||[]).filter(function(x){return x&&x.active!==false});title.textContent='Income remaining';sub.textContent='Active income sources';content.innerHTML='<div class="bo-detail-list">'+(income.length?income.map(function(x){return '<div class="bo-detail-row"><div class="bo-detail-date">Income</div><div><div class="bo-detail-name">'+(x.name||'Income')+'</div><div class="bo-detail-meta">'+(x.frequency||'Scheduled')+'</div></div><div class="bo-detail-amount">'+money(Math.abs(Number(x.amount||0)))+'</div></div>'}).join(''):'<div class="bo-empty">No active income sources.</div>')+'</div><a class="bo-detail-action" href="/control#income">Manage income</a>';
    } else if(kind.indexOf('forecast-')===0){
      var parts=kind.split('-'),forecastYear=Number(parts[1]),forecastMonth=Number(parts[2]),forecastEnd=calendarMonthEnd(forecastYear,forecastMonth),forecastLabel=new Date(forecastYear,forecastMonth-1,1).toLocaleString([], {month:'long',year:'numeric'});title.textContent=forecastLabel+' ending balance';sub.textContent='Calendar projection';content.innerHTML=forecastEnd==null?'<div class="bo-empty">This calendar projection is still loading.</div>':'<div class="bo-detail-breakdown"><div class="bo-detail-breakdown-row"><span>Projected ending</span><strong>'+money(forecastEnd)+'</strong></div></div><a class="bo-detail-action" href="/?view=calendar">Review calendar</a>';
    }
    drawer.dataset.source=kind;drawer.inert=false;document.body.classList.add('bo-detail-open');document.getElementById('boDetailClose').focus()
  }

  function buildHome(){
    if(location.pathname!=='/'||document.getElementById('boHome'))return;
    var view=new URLSearchParams(location.search).get('view')||'home';if(view==='calendar'||view==='reports'||view==='credit-cards'||view==='liabilities'||view==='bonus')return;
    document.body.classList.add('bo-home-active');installDetailDrawer();
    var home=document.createElement('main');home.id='boHome';home.className='bo-home is-active';home.innerHTML='<section class="bo-home-head"><div><h1>'+greeting()+', Ryan</h1><p>Here is what is happening with your cash flow.</p></div><div class="bo-month">'+new Date().toLocaleString([], {month:'long',year:'numeric'})+'</div></section><section class="bo-focus" id="boFocus" aria-live="polite"><div><small>Cash flow focus</small><strong>Loading calendar…</strong></div></section><div class="bo-week-head"><h2>Next 7 days</h2><span>Projected ending by day</span></div><section class="bo-week" id="boWeek" aria-label="Next seven projected days"></section><section class="bo-kpis" id="boHomeKpis"></section><section class="bo-home-grid"><article class="bo-panel"><h2>Upcoming bills</h2><div id="boUpcoming" class="bo-upcoming"><div class="bo-empty">Loading upcoming bills…</div></div></article><aside><article class="bo-panel"><h2>Quick actions</h2><div class="bo-actions"><a class="bo-action" href="/control#bills">＋ Add bill</a><a class="bo-action" href="/control#income">＋ Add income</a><a class="bo-action" href="/control#oneTime">＋ One-time item</a><a class="bo-action" href="/?view=calendar">Open calendar</a></div></article><article class="bo-panel bo-attention"><h2>Looking ahead</h2><div id="boAttention" class="bo-empty">Checking your month…</div></article></aside></section>';
    document.body.appendChild(home);
    var calendarMount=document.getElementById('mount'),refreshTimer=0;
    if(calendarMount)new MutationObserver(function(){clearTimeout(refreshTimer);refreshTimer=setTimeout(renderHomeCalendar,80)}).observe(calendarMount,{childList:true,subtree:true,characterData:true});
    var floorInput=document.getElementById('recommendationFloor');if(floorInput)floorInput.addEventListener('input',renderHomeCalendar);
    window.addEventListener('storage',renderHomeCalendar);
    renderHomeCalendar();
    fetch('/api/bills?home='+Date.now(),{cache:'no-store'}).then(function(r){return r.json()}).then(function(data){
      var upcoming=upcomingBills(data),openUpcoming=upcoming.filter(function(x){return !x.completed}),total=openUpcoming.reduce(function(s,x){return s+x.amount},0),income=(data.income||[]).filter(function(x){return x&&x.active!==false}).reduce(function(s,x){return s+Math.abs(Number(x.amount||0))},0);homeState.data=data;homeState.upcoming=upcoming;
      function renderMetrics(){var c=readCalendarMetrics(),forecast=remainingMonthEnds();homeState.metrics=c;var cards=[['upcoming','Upcoming (14 days)',openUpcoming.length+' due',money(total)+' remaining','▦'],['income','Income remaining',income,money(income)+' scheduled','♙']],outlook='<article class="bo-kpi bo-outlook-card"><div class="bo-kpi-label">Month-end outlook</div><div class="bo-outlook-values">'+forecast.map(function(x){var ready=x.end!=null,state=!ready?'':x.end<0?' is-negative':x.end<300?' is-low':'',status=!ready?'Loading calendar':x.end<0?'Needs attention':x.end<300?'Low balance':'Projected ending',display=ready?money(x.end):'—';return '<button class="bo-outlook-month'+state+'" type="button" data-bo-detail="forecast-'+x.year+'-'+x.month+'" aria-label="'+x.label+' '+x.year+' ending balance '+display+'. '+status+'"><span>'+x.shortLabel+'</span><strong>'+display+'</strong></button>'}).join('')+'</div><div class="bo-kpi-note">Ending balances through December</div></article>';document.getElementById('boHomeKpis').innerHTML=cards.map(function(x){return '<article class="bo-kpi is-clickable" data-bo-detail="'+x[0]+'" role="button" tabindex="0"><span class="bo-kpi-chevron">›</span><div class="bo-kpi-label">'+x[1]+'</div><div class="bo-kpi-value">'+(typeof x[2]==='number'?money(x[2]):x[2])+'</div><div class="bo-kpi-note">'+x[3]+'</div><div class="bo-kpi-icon">'+x[4]+'</div></article>'}).join('')+outlook;document.querySelectorAll('[data-bo-detail]').forEach(function(card){card.onclick=function(){openDetail(this.dataset.boDetail)};if(card.tagName!=='BUTTON')card.onkeydown=function(e){if(e.key==='Enter'||e.key===' '){e.preventDefault();openDetail(this.dataset.boDetail)}}});renderHomeCalendar();window.dispatchEvent(new CustomEvent('billsos:home-metrics-ready'))}
      renderMetrics();window.addEventListener('billsos:calendar-ready',renderMetrics);
      document.getElementById('boUpcoming').innerHTML=upcoming.length?upcoming.map(function(x){return upcomingRow(x,false)}).join(''):'<div class="bo-empty">No bills due in the next 14 days.</div>'
    }).catch(function(){document.getElementById('boUpcoming').innerHTML='<div class="bo-empty">Could not load upcoming bills.</div>'})
  }

  function selectControlTab(){if(location.pathname.indexOf('/control')!==0)return;var tab=controlSection();if(typeof window.showTab==='function')window.showTab(tab);syncSidebarActive(tab);document.body.classList.remove('bo-open')}
  window.addEventListener('hashchange',selectControlTab);
  function install(){addFont();addStyles();document.body.classList.add('bo-app');installSidebar();installAppearance();selectControlTab();buildHome();focusCalendarDate()}
  // This script is emitted at the end of body; the shell can mount before deferred scripts finish.
  install();
})();
</script>`;

fs.readFileSync = function patchedReadFileSync(filePath, options) {
  const result = originalReadFileSync.apply(this, arguments);
  const name = String(filePath || '');
  const encoding = typeof options === 'string' ? options : options && options.encoding;
  const isText = !encoding || encoding === 'utf8' || encoding === 'utf-8';
  const isDashboard = name.endsWith('generated-v5.html');
  const isControl = name.endsWith('control.html');
  const isLegacy = name.endsWith('index.html');
  if (!isText || (!isDashboard && !isControl && !isLegacy)) return result;
  let html = Buffer.isBuffer(result) ? result.toString('utf8') : String(result);
  html = html.replace('</head>', '<link rel="stylesheet" href="/interactions.css?v=20261211design">\n</head>');
  if (isDashboard) {
    if (!html.includes('dark-calendar-contrast.css')) html = html.replace('</head>', '<link rel="stylesheet" href="/dark-calendar-contrast.css?v=20261005homefocus1">\n</head>');
    html = upsertScript(html, '<script defer src="/amount-balance-hotfix.js?v=20260826fy2027a"></script>');
    html = upsertScript(html, '<script id="billsosCrossDeviceSyncV2" defer src="/billsos-cross-device-sync-v2.js?v=20260930datereset1"></script>');
    html = upsertScript(html, '<script defer src="/billsos-balance-editor.js?v=20260812balanceeditor1"></script>');
  }
  html = upsertScript(html, '<script defer src="/billsos-sidebar-calculator.js?v=20260828rowcollapse1"></script>');
  // The server knows the body markup; give it its final shell class before first paint.
  html = html.replace(/<body([^>]*)>/i, (_match, attributes) => {
    if (/\bclass=["']/.test(attributes)) return '<body'+attributes.replace(/\bclass=(["'])(.*?)\1/i, (_m, quote, classes) => 'class='+quote+classes+(classes.split(/\s+/).includes('bo-app')?'':' bo-app')+quote)+'>';
    return '<body'+attributes+' class="bo-app">';
  });
  if (!html.includes('id="boStyles"')) html = html.replace('</head>', '<style id="boStyles">'+APP_STYLES+'</style>\n</head>');
  if (!html.includes('id="boFont"')) html = html.replace('</head>', '<link id="boFont" rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=Newsreader:opsz,wght@6..72,400;6..72,500;6..72,600&display=swap">\n</head>');
  if (isControl || isLegacy) {
    for (const [id, file] of [['billsosDesignCss','billsos-design.css'],['billsosImpactCss','billsos-impact.css'],['billsosDarkA11yCss','billsos-dark-a11y.css']]) {
      if (!html.includes('id="'+id+'"')) html = html.replace('</head>', '<link id="'+id+'" rel="stylesheet" href="/'+file+'?v=20261106firstpaint1">\n</head>');
    }
  }
  if (!html.includes('id="billsosRouteBoot"')) html = html.replace('</head>', '<script id="billsosRouteBoot">(function(){var root=document.documentElement,path=location.pathname,view=new URLSearchParams(location.search).get("view")||"home";if(path!=="/"&&path!=="/generated")return;root.setAttribute("data-billsos-view",view);if(view==="credit-cards"||view==="liabilities"||view==="reports"||view==="bonus")root.classList.add(view==="bonus"?"credit-cards-active":view+"-active")})()</script><style>html[data-billsos-view="home"] body>.wrap{display:none!important}</style>\n</head>');
  if (!html.includes('id="billsosMidnightCss"')) html = html.replace('</head>', '<script>try{document.documentElement.setAttribute("data-billsos-theme",localStorage.getItem("billsos-theme-v2")||"dark")}catch(_){document.documentElement.setAttribute("data-billsos-theme","dark")}</script><link id="billsosMidnightCss" rel="stylesheet" href="/midnight.css?v=20261106midnight1">\n</head>');
  if (!html.includes('id="billsosAppUi"')) html = html.replace('</body>', appUi + '\n</body>');
  return Buffer.isBuffer(result) ? Buffer.from(html, 'utf8') : html;
};
