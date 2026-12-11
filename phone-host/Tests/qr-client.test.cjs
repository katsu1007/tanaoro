const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const html=fs.readFileSync(require('node:path').join(__dirname,'../web/index.html'),'utf8');
const script=html.match(/<script>([\s\S]+)<\/script>/)[1];
const els=new Map();let updates=0;
const get=k=>{if(!els.has(k))els.set(k,{focus(){this.focused=true},scrollIntoView(){this.scrolled=true}});return els.get(k)};
const w={webkit:{messageHandlers:{tanaHostQR:{}}}};
vm.runInNewContext(script,{window:w,document:{getElementById:get},fetch:async()=>({ok:true,status:200,json:async()=>({who:0,joined:[true,true],products:['001','002','003'].map(code=>({code:'TANAORO-DEMO-'+code,label:'Test '+code})),people:Array.from({length:2},()=>({rev:0,qty:[null,null,null],done:false})),locked:true,left:3,totals:[0,0,0]})}),localStorage:{getItem:()=>null,setItem(){updates++}},sessionStorage:{getItem:()=>null,setItem(){}},setInterval(){},addEventListener(){},setTimeout,clearTimeout,AbortController});
(async()=>{
 get('code').value='01234567012345670123456701234567';await get('join').onsubmit({preventDefault(){}});
 assert.equal(typeof w.tanaHostRead,'function');
 assert.equal(w.tanaHostRead('TANAORO-DEMO-002'),true);
 assert(get('qty1').focused);assert.equal(get('qty0').focused,undefined);
 assert.equal(w.tanaHostRead('https://example.org/'),false);
 assert.equal(updates,0); console.log('PASS QR focuses correct product, unrelated code rejected, no quantity written just by scanning');
})().catch(e=>{console.error(e);process.exitCode=1})
