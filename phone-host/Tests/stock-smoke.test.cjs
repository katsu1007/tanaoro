const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const dir=path.join(__dirname,'..'),h=fs.readFileSync(path.join(dir,'web/index.html'),'utf8');
assert.match(h,/部署区分/);
assert.match(h,/tanaStockScope/);
assert.match(h,/tanaStockStart/);
assert.match(h,/未棚卸/);
assert.doesNotMatch(h,/見本ボルト|見本ナット/);
console.log('PASS scope controls and unfinished-item state');
