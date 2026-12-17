'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function read(file) {
  return fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
}

function loadHotfixMatchers() {
  const source = read('amount-balance-hotfix.js');
  const start = source.indexOf('function keyIdentity');
  const end = source.indexOf('function oneDates');
  assert.ok(start > -1 && end > start, 'expected matching helpers in amount-balance-hotfix.js');
  const context = { Number, Date, Object };
  vm.runInNewContext(source.slice(start, end), context);
  return context;
}

test('calendar date matching is scoped to one occurrence month', () => {
  const generated = read('generated-v5.html');
  const hotfix = read('amount-balance-hotfix.js');
  const key = '2027-09-01|Discover|-125';
  const edit = { sourceId: 'card', date: '2027-09-09' };
  const context = { DATE_KEY: 'dates', AMOUNT_KEY: 'amounts',
    projectionAdjustments: type => type === 'dates' ? { [key]: edit } : {} };
  for (const name of ['rowKey', 'matchingOverride', 'validIso', 'applyCardEdits']) {
    const fn = generated.split('\n').find(line => line.startsWith('function ' + name + '('));
    assert.ok(fn, name);
    vm.runInNewContext(fn, context);
  }
  const rows = ['08','09','10'].map(month => ({
    iso: '2027-' + month + '-01', name: 'Discover', amount: -125, sourceId: 'card'
  }));
  const project = (month, input = rows) => Array.from(context.applyCardEdits(input,month,2027), r => r.iso);
  assert.deepEqual(project(8), ['2027-08-01']);
  assert.deepEqual(project(9), ['2027-09-09']);
  assert.deepEqual(project(10), ['2027-10-01']);
  const other = { ...rows[1], sourceId: 'other' };
  assert.deepEqual(project(9,[other]), ['2027-09-01']);
  assert.deepEqual(project(9,[...rows,other]), ['2027-09-01','2027-09-01']);
  edit.deleted = true;
  assert.deepEqual(project(9), ['2027-09-01']);
  assert.match(hotfix, /function occurrenceMonth\(key, edit\)/);
  assert.match(hotfix, /occurrenceMonth\(candidate, map\[candidate\]\) === month/);
});

test('calendar rendering can carry a source row into a different month', () => {
  const generated = read('generated-v5.html');
  assert.match(generated, /function allModelRows\(model\)/);
  assert.match(generated, /rows=applyCardEdits\(allRows,month,year\)/);
  assert.match(generated, /String\(row\.iso\|\|row\.date\|\|''\)\.slice\(0,7\)===mv/);
});

test('a September Discover move does not relocate August or October Discover', () => {
  const { matchingOverride } = loadHotfixMatchers();
  const dateMap = {
    '2026-09-01|Discover|-125': {
      date: '2026-09-09',
      originalDate: '2026-09-01',
      status: 'moved',
      updatedAt: '2026-09-03T01:00:00.000Z'
    }
  };

  assert.equal(matchingOverride(dateMap, '2026-09-01|Discover|-125').date, '2026-09-09');
  assert.equal(matchingOverride(dateMap, '2026-09-01|Discover|-125.00').date, '2026-09-09');
  assert.equal(matchingOverride(dateMap, '2026-08-09|Discover|-125'), null);
  assert.equal(matchingOverride(dateMap, '2026-10-09|Discover|-125'), null);
});

test('an in-month Discover move keeps the month starting balance and later ending balance', () => {
  const start = 4974.92;
  function closeDays(byDay) {
    let run = start;
    const out = {};
    for (let day = 1; day <= 10; day++) {
      const begin = run;
      (byDay[day] || []).forEach(row => { run += row.amount; });
      out[day] = { begin, end: run };
    }
    return out;
  }

  const before = closeDays({
    1: [{ name: 'Discover', amount: -125 }],
    9: [{ name: 'Other', amount: -40 }]
  });
  const after = closeDays({
    1: [],
    9: [{ name: 'Other', amount: -40 }, { name: 'Discover', amount: -125 }]
  });

  assert.equal(after[1].begin, before[1].begin);
  assert.equal(after[1].end, before[1].end + 125);
  assert.equal(after[8].end, before[8].end + 125);
  assert.equal(after[9].end, before[9].end);
  assert.equal(after[10].end, before[10].end);
});

test('the calendar projects a funding edit from the saved API snapshot with a stale browser cache', async () => {
  const { applyCalendarStatePatch } = require('../bills-data-integrity');
  const key = '2027-03-19|Fund Spending Account|-2250';
  const transfer = {id:'fund',name:'Fund Spending Account',date:'2027-03-19',amount:-2250,type:'transfer'};
  const stamp = '2026-11-10T14:00:00Z';
  const data = applyCalendarStatePatch({oneTimeEvents:[transfer]}, {baseRevision:-1,calendarState:{
    amountAdjustments:{[key]:{amount:2000,updatedAt:stamp}},
    dateAdjustments:{[key]:{date:'2027-04-02',originalDate:transfer.date,updatedAt:stamp}}
  }}, stamp);
  const html = require('node:fs').readFileSync(require('node:path').join(__dirname,'..','generated-v5.html'),'utf8');
  const script = html.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replace('bindRiskFloor();\nload();','window.testProjection={loadBillsData,applyCardEdits};');
  const window = {};
  const localStorage = {getItem:() => JSON.stringify({[key]:{amount:2250,date:transfer.date,updatedAt:'2026-11-09T14:00:00Z'}})};
  const sessionStorage = {getItem:() => null};
  new Function('window','document','localStorage','sessionStorage','fetch',script)(
    window,{getElementById:()=>null},localStorage,sessionStorage,async()=>({ok:true,json:async()=>data}));
  await window.testProjection.loadBillsData();
  const rows = [{...transfer,iso:transfer.date}];
  assert.equal(window.testProjection.applyCardEdits(rows,3,2027).length,0);
  const [funding] = window.testProjection.applyCardEdits(rows,4,2027);
  assert.equal(funding.iso,'2027-04-02');
  assert.equal(funding.amount,-2000);
});

test('calendar cards and their editor retain the projected amount despite stale local edits', () => {
  const fs = require('node:fs'), path = require('node:path');
  const editor = fs.readFileSync(path.join(__dirname,'..','billsos-card-editor.js'),'utf8');
  const template = fs.readFileSync(path.join(__dirname,'..','generated-v5.html'),'utf8');
  const renderAmount = new Function('amountFromKey','read','AMOUNT_KEY',
    editor.slice(editor.indexOf('  function signedAmountFor('), editor.indexOf('  function renderedDate(')) +
    '\nreturn signedAmountFor;')(() => -2250, () => ({transfer:{amount:2250}}), 'amount');
  assert.match(template, /data-projected-amount="'\+r.amount/);
  assert.match(editor, /signed=signedAmountFor\(key,row\)/);
  assert.match(editor, /amount=amountFor\(key,row\)/);
  assert.equal(renderAmount('transfer',{dataset:{projectedAmount:'-2000'}}), -2000);
  assert.equal(renderAmount('transfer',{dataset:{projectedAmount:'0'}}), 0);
  assert.equal(renderAmount('transfer',{dataset:{}}), -2250);
});

test('calendar resets remain a draft until Save and can be discarded with Cancel', async () => {
  const source = read('billsos-card-editor.js');
  const start = source.indexOf('  function closeEditor(');
  const end = source.indexOf('  function updateSplitTotal(', start);
  const amount = {value:'125.00', addEventListener() {}};
  const date = {value:'2026-09-09', addEventListener() {}};
  const saveButton = {};
  const status = {style:{}};
  let open;
  const writes = [];
  const context = {
    document: {
      querySelector: () => open,
      createElement: () => ({
        dataset:{}, style:{}, setAttribute() {},
        remove() { open = null; },
        querySelector(selector) {
          return {'.amountInput':amount,'.dateInput':date,'[data-action="save"]':saveButton,'.billsosCardEditError':status}[selector];
        },
        querySelectorAll: () => [amount,date,saveButton]
      }),
      body:{appendChild(popover) {
        open = popover;
        amount.value = '125.00';
        date.value = '2026-09-09';
      }}
    },
    amountFromKey: () => -200,
    amountFor: () => 125,
    dateFor: () => '2026-09-09',
    originalDate: () => '2026-09-01',
    validDate: (value) => !!value,
    formatDate: (value) => value,
    innerHeight: 800, innerWidth: 1000,
    setTimeout() {},
    async confirmCloudSave() { return {ok:true,confirmed:true}; },
    async wait() {},
    location:{reload() {}},
    saveEditAtomically(key,nextAmount,nextDate) {
      writes.push([key,nextAmount,nextDate]);
      return {ok:true};
    }
  };
  vm.runInNewContext(source.slice(start,end),context);
  const key = '2026-09-01|Discover|-200';
  const anchor = {getBoundingClientRect:() => ({left:20,bottom:30})};
  const click = (action) => open.onclick({target:{dataset:{action}},preventDefault() {}});
  context.openEditor({},key,anchor);
  await click('reset-amount');
  await click('reset-date');
  assert.equal(amount.value,'200.00');
  assert.equal(date.value,'2026-09-01');
  assert.deepEqual(writes,[]);
  await click('cancel');
  assert.equal(open,null);
  assert.deepEqual(writes,[]);
  context.openEditor({},key,anchor);
  await click('reset-date');
  await click('save');
  assert.deepEqual(writes,[[key,'125.00','2026-09-01']]);
});
