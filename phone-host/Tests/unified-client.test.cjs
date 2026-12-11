const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../web/index.html'),'utf8');
const script=html.match(/<script>([\s\S]+)<\/script>/)[1];
async function client(native){
 const els=new Map(),messages=[],get=id=>{if(!els.has(id))els.set(id,{});return els.get(id)};
 const handlers=native?{tanaHostQR:{},tanaHostExport:{postMessage:x=>messages.push(x)}}:null;
 await (async()=> {
 let webKit=native?{messageHandlers:handlers}:undefined;
 const w={webkit:webKit,location:{hash:native?'':'#12345678123456781234567812345678',pathname:'/'},history:{replaceState(){}}};
 vm.runInNewContext(script,{window:w,document:{getElementById:get},localStorage:{getItem(){},setItem(){}},sessionStorage:{getItem(){},setItem(){}},setInterval(){},addEventListener(){},setTimeout,clearTimeout,AbortController,URLSearchParams,
 fetch:async()=>({status:200,ok:true,json:async()=>({who:0,joined:[true,true],products:['001','002','003'].map(code=>({code:'TANAORO-DEMO-'+code,label:'Test '+code})),people:[{rev:1,done:true,qty:[3,null,0]},{rev:1,done:true,qty:[null,5,0]}],locked:true,left:0,exportable:true,totals:[3,5,0]})})});
 if(native){assert.equal(typeof w.tanaJoinHost,'function');await w.tanaJoinHost('12345678123456781234567812345678')}
 else await new Promise(resolve=>setImmediate(resolve));
 })();
 assert.equal(get('nativeQR').hidden,!native);
 assert.equal(get('guestLiveQR').hidden,native);
 assert.equal(get('exportCSV').hidden,!native);
 if(native){assert.equal(get('exportCSV').disabled,false);get('exportCSV').onclick();assert.deepEqual(messages,['export'])}
}
(async()=>{await client(true);await client(false);console.log('PASS local host auto-join, browser has Web camera launcher, host-only export')})().catch(e=>{console.error(e);process.exitCode=1})
