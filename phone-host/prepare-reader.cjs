const fs=require('node:fs'),crypto=require('node:crypto'),assert=require('node:assert/strict');
const file=process.argv[2],dest=process.argv[3];
const src=fs.readFileSync(file);
assert.equal(crypto.createHash('sha256').update(src).digest('hex'),'694c60cc5918eccb09ade22ca61e2c20e5cfdccb43dfd49dee8892061f449170');
let s=src.toString('utf8');
function once(a,b){assert(s.includes(a),a);s=s.replace(a,b)}
once('<title>棚卸しスキャナ｜QR対応試し版</title>','<title>いつもの棚卸し</title><meta http-equiv="Content-Security-Policy" content="default-src file: data: blob:; script-src file: \'unsafe-inline\' \'unsafe-eval\'; style-src file: \'unsafe-inline\'; connect-src \'none\'; img-src file: data: blob:; frame-src \'none\'">');
once('https://cdn.tailwindcss.com','tailwind.js');
once('https://cdn.sheetjs.com/xlsx-0.20.2/package/dist/xlsx.full.min.js','sheetjs.js');
s=s.replace(/<link href="https:\/\/fonts\.googleapis\.com[^>]+>/,'');
once("https://cdn.jsdelivr.net/npm/encoding-japanese@2.2.0/encoding.min.js","encoding.js");
once(`function downloadBlob(blob, filename) {
      const a`,`function downloadBlob(blob, filename) {
      const bridge=window.webkit?.messageHandlers?.tanaReaderExport;
      if(bridge){
        if(blob.size>5*1024*1024){showToast('5MBを超える出力は分けてください','warn');return;}
        const loader=new FileReader();
        loader.onload=()=>bridge.postMessage({name:filename,data:String(loader.result).split(',')[1]});
        loader.onerror=()=>showToast('ファイルを作れませんでした','error');
        loader.readAsDataURL(blob);
        return;
      }
      const a`);
once("XLSX.writeFile(wb, filename);","downloadBlob(new Blob([XLSX.write(wb,{type:'array',bookType:'xlsx'})]),filename);");
const legacyButton=s.match(/^        <button id="btnOpenRoomModal"[^>]*>[^<]*<\/button>\n/m);
assert(legacyButton,"Expected the legacy sharing button in the pinned reader");
once(legacyButton[0],'');
once(`      document.getElementById('btnOpenRoomModal').addEventListener('click', () => {
        document.getElementById('roomModal').classList.remove('hidden');
      });
`,'');
assert.doesNotMatch(s,/btnOpenRoomModal/);
assert.match(s,/<button id="btnOpenImportModal"/);
assert.match(s,/tanaNativeRead/);
for(const m of s.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g))if(m[1].trim())new(require('node:vm').Script)(m[1]);
const core=s.match(/<script id="departmentCore">([\s\S]*?)<\/script>/)[1];
const m=eval(core+'\ncore');
const r=m.sample(1);assert.equal(r[0].parts[1],'0001');assert.equal(m.result(m.sample(2)[0],{[r[0].key]:'other'},{}).value,12);
assert.equal(m.result(r[0],{[r[0].key]:'own'},{[r[0].key]:0}).value,0);
fs.writeFileSync(dest,s);
console.log('PASS unchanged reader source hash, local dependency paths, CSV dept/zero logic and JS syntax');
