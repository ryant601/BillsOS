const test = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const source = file => readFileSync(join(__dirname, '../ios', file), 'utf8');
const appearance = source('BillsOS/Appearance.swift');
const calendar = source('BillsOSMac/MacCalendarView.swift');

function luminance(hex) {
  const channels = hex.match(/../g).map(pair => parseInt(pair,16)/255)
    .map(c => c <= 0.04045 ? c/12.92 : ((c+0.055)/1.055)**2.4);
  return channels[0]*0.2126 + channels[1]*0.7152 + channels[2]*0.0722;
}

test('Mac popover details and links have at least 4.5:1 contrast in all palettes', () => {
  const [,darkDetail,lightDetail] = appearance.match(/let detail = Color\(rgb: scheme == \.dark \? 0x(\w+) : 0x(\w+)\)/);
  const palettes = [...appearance.matchAll(/case \(\.(\w+), (\.dark|_)\):\s+PaletteColors\(start: 0x(\w+), end: 0x(\w+), accent: 0x(\w+), surface: 0x(\w+)\)/g)];
  assert.equal(palettes.length,8);
  for (const [,name,mode,start,end,accent,surface] of palettes) {
    const dark = mode === '.dark';
    const panel = dark ? end : surface;
    for (const [text,bg] of [[dark ? darkDetail : lightDetail,panel],[accent,panel],[accent,start],[accent,end]]) {
      const a = luminance(text), b = luminance(bg);
      const ratio = (Math.max(a,b)+0.05)/(Math.min(a,b)+0.05);
      assert.ok(ratio >= 4.5, name+' '+mode+' '+text+' on '+bg+' '+ratio);
    }
  }
});

test('dark calendar forecast styling stays inside the forecast and both popovers own their surface', () => {
  const header = calendar.slice(calendar.indexOf('if canViewBank { accountSummary }'), calendar.indexOf('} else if canViewBank'));
  assert.match(header,/forecast\(low: low\)\s+\.foregroundStyle\(theme.paper\)\s+\.tint\(theme.highlight\)\s+\.environment\(\\.colorScheme, .dark\)/);
  assert.doesNotMatch(header.slice(header.indexOf('.padding(.horizontal')), /\.environment\(|\.foregroundStyle\(/);
  for (const view of [calendar,source('BillsOS/SpendingView.swift')]) {
    assert.match(view,/\.popover\(isPresented:[^]*?\.sparedayPopoverSurface\(\)/);
  }
});
