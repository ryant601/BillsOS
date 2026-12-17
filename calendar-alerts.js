'use strict';
const mobile = require('./mobile-api');
const clock = new Intl.DateTimeFormat('en-CA', {timeZone:'America/New_York',
  year:'numeric',month:'2-digit',day:'2-digit',weekday:'short',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
function slot(now) {
  const p = Object.fromEntries(clock.formatToParts(now).map(x=>[x.type,x.value]));
  const minute = Number(p.hour)*60+Number(p.minute);
  const kind = minute>=420 && minute<450 && p.weekday==='Mon' ? 'weekly'
    : minute>=450 && minute<480 ? 'daily' : minute>=480 && minute<510 ? 'relief' : null;
  return {kind,date:[p.year,p.month,p.day].join('-')};
}
function bill(row) {
  return row.canComplete && row.amount<0 && !row.incomeSource &&
    !/transfer|fund(?:ing)? (?:the )?(?:everyday )?spending|sweep|reconciliation|balance adjustment/i.test(row.name);
}
function summary(days, date, kind) {
  const start = days.findIndex(d=>d.date===date);
  const span = kind==='weekly'?7:1;
  if (start<0 || days.length<start+span) return null;
  const rows = days.slice(start,start+span).flatMap(d=>d.items).filter(r=>bill(r)&&!r.completed);
  const when = span===7?'this week':'today';
  return {kind,date,rows,title:span===7?'Your week ahead':'Today’s bills',
    body:rows.length ? rows.length+' bill'+(rows.length===1?' is':'s are')+' still on your list for '+when+'.'
      :'You’re all caught up for '+when+'. No bills left to check off.'};
}
function completion(before,after,legacy) {
  const previous=mobile.calendarState(before,legacy).completed;
  const current=mobile.calendarState(after,legacy).completed;
  const ids=new Set(Object.keys(current).filter(id=>current[id]&&!previous[id]));
  if (!ids.size) return null;
  const rows=mobile.snapshot(after,legacy).days.flatMap(d=>d.items).filter(r=>ids.has(r.id)&&bill(r));
  if (!rows.length) return null;
  return {kind:'paid',date:rows[0].date,rows,title:'Nicely done!',body:rows.length===1
    ? 'One more bill marked paid. That’s one less thing on your list.'
    : rows.length+' bills marked paid. Great progress!'};
}
function relief(choices,days,date) {
  const best=choices.filter(c=>{
    const row=days.find(d=>d.date===c.from)?.items.find(r=>r.name===c.name);
    // Moving part or all later only increases interim balances. Never advance a payment.
    return row && bill(row) && !row.completed && c.from>=date && (!c.firstDate || c.firstDate===c.from)
      && (c.to||c.secondDate)>c.from && c.lowestAfter>c.lowestBefore;
  }).sort((a,b)=>(b.lowestAfter-b.lowestBefore)-(a.lowestAfter-a.lowestBefore))[0];
  if (!best) return null;
  return {kind:'relief',date,rows:[best],title:'A little breathing room',
    body:'A timing change could raise your projected low balance. Review it in Plan ahead before making changes.',
    signature:JSON.stringify([best.name,best.from,best.to||best.secondDate,best.amount||best.secondAmount])};
}
function prepare(data,legacy,{kind,date}) {
  const days=mobile.snapshot(data,legacy).days;
  if (kind!=='relief') return summary(days,date,kind);
  const state=mobile.calendarState(data,legacy);
  const floor=Number(state.recommendationPreferences?.mobileFloor?.value??950);
  return relief(require('./mobile-workspace').suggestions(data,date,floor),days,date);
}
const dollars=new Intl.NumberFormat('en-US',{style:'currency',currency:'USD'});
function payload(event,names,paidAmounts=false) {
  const {kind,date,title,rows}=event;
  let body=event.body;
  if (kind==='paid' && rows.length && (names || paidAmounts)) {
    const details=rows.slice(0,4).map(row=>{
      const name=String(row.name || '').replace(/\s+/g,' ').trim();
      const label=names && name ? Array.from(name).slice(0,48).join('') : 'Bill';
      const amount=paidAmounts && Number.isFinite(row.amount) ? dollars.format(Math.abs(row.amount)) : '';
      return rows.length===1 ? label+' marked paid'+(amount?' · '+amount:'')
        : [names?label:'',amount].filter(Boolean).join(' · ');
    });
    body=rows.length===1 ? details[0] : rows.length+' bills marked paid\n'+details.join('\n')+
      (rows.length>4?'\n+'+(rows.length-4)+' more':'');
  } else if (names && rows.length) {
    const labels=rows.slice(0,4).map(r=>String(r.name).slice(0,40)).join(', ');
    body+=' '+labels+(rows.length>4?' and '+(rows.length-4)+' more':'');
  }
  return {kind,date,alert:{title,body},destination:kind==='relief'?'suggestions':'calendar'};
}
module.exports={slot,summary,completion,relief,prepare,payload};
