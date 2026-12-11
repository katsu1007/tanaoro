const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),vm=require('node:vm');
const html=fs.readFileSync(process.argv[2]||path.join(__dirname,'../web/index.html'),'utf8');
const els=new Map(),el=id=>{if(!els.has(id))els.set(id,{focus(){},scrollIntoView(){this.scrolled=true}});return els.get(id)};
const products=[{code:'0000000000042',label:'Fixture item',scope:1,unit:'枚'},{code:'',label:'',scope:0},{code:'QR-SECOND',label:'Second fixture',scope:1,unit:'個'}];
let me={qty:[null,null,null],rev:0,done:false},stamp=0,payload=[];
const state=()=>({products,locked:true,scopeEditable:false,who:1,people:[{qty:[],rev:0},me],joined:[true,true],left:2,totals:me.qty,book:['80',null,'7'],variance:[me.qty[0]==null?null:String(me.qty[0]-80),null,me.qty[2]==null?null:String(me.qty[2]-7)],stamp:String(stamp)});
let network=true;
const decoder=process.env.TANA_JSQR??path.join(__dirname,'../web/jsqr.js');
const scanRequests=[],received={},memory=new Map();
let sender=null;
const window={jsQR:require(decoder),location:{origin:'http://192.168.2.13:8765',hash:''},open:url=>{
 const u=new URL(url);scanRequests.push(u);
 sender={postMessage(){},close(){}};return sender;
}};
const qrRows=['111111100110101111111', '100000101110101000001', '101110100001001011101', '101110100111101011101', '101110101111101011101', '100000100101001000001', '111111101010101111111', '000000000100000000000', '101010100100100010010', '011110000111010101010', '101110111111011100101', '101101010111110111010', '100110100111011100101', '000000001110001101010', '111111100000100010111', '100000100110001101001', '101110101100101000101', '101110100111010101010', '101110101011011010101', '100000100101110001000', '111111101101011010101'];
const scale=5,quiet=4,side=(qrRows.length+quiet*2)*scale;
const rgba=new Uint8ClampedArray(side*side*4);
rgba.fill(255);
for(let y=0;y<side;y++)for(let x=0;x<side;x++){
 if(qrRows[(y/scale|0)-quiet]?.[(x/scale|0)-quiet]==='1')rgba.fill(0,(y*side+x)*4,(y*side+x)*4+3);
}
const canvas={getContext(){return {drawImage(){},getImageData(){return {data:rgba,width:side,height:side}}}}};
class FakePhoto { constructor(){this.naturalWidth=side;this.naturalHeight=side;} set src(_){this.onload()} }
vm.runInNewContext(html.match(/<script>([\s\S]+)<\/script>/)[1],{window,document:{getElementById:el,createElement:()=>canvas},Image:FakePhoto,URL:{createObjectURL:()=> 'blob:fixture',revokeObjectURL(){}},localStorage:{getItem:k=>memory.get(k),setItem:(k,v)=>memory.set(k,v),removeItem:k=>memory.delete(k)},sessionStorage:{getItem(){},setItem(){}},fetch:async(_url,options)=>{if(!network)throw Error('offline');if(options.method==='PUT'){me=JSON.parse(options.body);payload.push(me);stamp++}return {ok:true,status:200,json:async()=>state()}},setTimeout:(f,ms)=>ms>10000?0:setTimeout(f,ms),clearTimeout,AbortController,setInterval(){},URL,URLSearchParams,crypto:require('node:crypto').webcrypto,addEventListener:(k,f)=>{received[k]=f}});
(async()=>{
 await window.tanaJoinHost('12345678123456781234567812345678');
 assert.equal(el('guestWork').hidden,false);assert.equal(el('scopeBox').hidden,true);
 el('guestLiveQR').onclick();assert.equal(scanRequests.length,1);
 assert.equal(scanRequests[0].origin,'https://shelf-live-qr-7f3a.chummycupcake256.chatgpt.site');assert.equal(scanRequests[0].search,'');
 const params=new URLSearchParams(scanRequests[0].hash.slice(1));
 assert.equal(params.get('host'),'http://192.168.2.13:8765');assert.equal(params.has('key'),false);
 const decoded=window.jsQR(rgba,side,side,{inversionAttempts:'attemptBoth'});
 assert.equal(decoded.data,'0000000000042');
 const data={type:'tanaoro-scan',ticket:params.get('ticket'),code:decoded.data};
 received.message({origin:'https://example.org',source:sender,data});
 assert.notEqual(el('guestProduct').textContent,'Fixture item');
 received.message({origin:scanRequests[0].origin,source:{},data});
 assert.notEqual(el('guestProduct').textContent,'Fixture item');
 received.message({origin:scanRequests[0].origin,source:sender,data});
 assert.match(el('scanStatus').textContent,/読めました/);assert.equal(el('guestTotal').textContent,'未カウント');assert.equal(el('guestBook').textContent,'80 枚');assert.equal(el('guestVariance').textContent,'—');assert.equal(el('guestItemCount').textContent,'2');
 assert.equal(el('guestProduct').textContent,'Fixture item');assert.equal(el('guestAmount').hidden,false);assert.equal(payload.length,0);
 assert.equal(window.tanaHostRead('NOPE'),false);
 assert.match(el('scanStatus').textContent,/対象にありません/);assert.equal(el('guestAmount').hidden,true);
 assert.equal(window.tanaHostRead('0000000000042'),true);network=false;
 el('guestQty').value='0';el('guestQty').valueAsNumber=0;el('guestSaveNext').onclick();assert.equal(scanRequests.length,2);
 await new Promise(r=>setTimeout(r,0));assert.match(el('status').textContent,/送信待ち/);
 assert.equal(window.tanaHostRead('QR-SECOND'),true);assert.equal(el('guestProduct').textContent,'Second fixture');
 el('guestQty').value='7';el('guestQty').valueAsNumber=7;el('guestEntry').onsubmit({preventDefault(){}});
 await new Promise(r=>setTimeout(r,0));network=true;await window.tanaRefresh();await window.tanaRefresh();
 assert.equal(JSON.stringify(me.qty),'[0,null,7]');assert.equal(payload.length,2);assert.equal(el('guestTotal').textContent,'7 個');assert.equal(el('guestVariance').textContent,'0 個');assert.equal(el('guestMatchCount').textContent,'1');assert.equal(el('guestDiffCount').textContent,'1');
 console.log('PASS guest select known and reject unknown, record explicit zero, continue offline and send both');
})().catch(e=>{console.error(e);process.exitCode=1});
