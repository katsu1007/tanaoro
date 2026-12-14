const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../web/index.html'),'utf8');
const script=html.match(/<script>([\s\S]+)<\/script>/)[1];
async function run(native,snapshot){
 const els=new Map(),get=id=>{if(!els.has(id))els.set(id,{setAttribute(k,v){this[k]=v},scrollIntoView(){}});return els.get(id)};
 const classes=new Set();
 const w={webkit:native?{messageHandlers:{tanaHostQR:{}}}:undefined,location:{hash:'',pathname:'/'},history:{replaceState(){}}};
 vm.runInNewContext(script,{window:w,document:{getElementById:get,body:{classList:{add:c=>classes.add(c)}}},localStorage:{getItem(){},setItem(){}},sessionStorage:{getItem(){},setItem(){}},setInterval(){},addEventListener(){},setTimeout,clearTimeout,AbortController,URLSearchParams,fetch:async()=>({status:200,ok:true,json:async()=>snapshot})});
 await w.tanaJoinHost('12345678123456781234567812345678');
 return {classes,get};
}
(async()=>{
 const products=[{code:'A1',label:'Item one',scope:1,unit:'箱'},{code:'A2',label:'Item two',scope:1,unit:'箱'},{code:'A3',label:'Item three',scope:1,unit:'箱'}];
 const snap={who:1,joined:[true,true,true],removed:[false,false,true],products,people:[{done:false},{rev:1,qty:[60,null,5],done:false},{done:true}],locked:true,left:1,totals:[60,null,5],book:['60','60','7'],variance:['0',null,'-2'],stamp:'s1'};
 const host=await run(true,{...snap,who:0});
 assert.equal(host.classes.has('guest'),false);
 assert.match(host.get('roster').textContent,/担当C：外した（数は残す）/);
 const guest=await run(false,snap);
 assert.equal(guest.classes.has('guest'),true);
 const g=guest.get;
 assert.equal(g('guestCount0').textContent,'数:60');assert.equal(g('guestBookList0').textContent,'/ 現:60箱');assert.equal(g('guestBadge0').textContent,'一致');
 assert.equal(g('guestCount1').textContent,'数:—');assert.equal(g('guestBadge1').textContent,'未');
 assert.equal(g('guestBadge2').textContent,'-2');
 g('gt-open').onclick();
 assert.equal(g('gt-open')['aria-pressed'],'true');assert.equal(g('gt-all')['aria-pressed'],'false');assert.equal(g('g-open')['aria-pressed'],'true');
 assert.match(g('guestResults').innerHTML,/guestPick1/);assert.doesNotMatch(g('guestResults').innerHTML,/guestPick0|guestPick2/);
 g('gt-diff').onclick();assert.match(g('guestResults').innerHTML,/guestPick2/);assert.doesNotMatch(g('guestResults').innerHTML,/guestPick0|guestPick1/);
 g('gt-all').onclick();assert.match(g('guestResults').innerHTML,/guestPick0.*guestPick1.*guestPick2/s);
 console.log('PASS guest look applies only in browsers, list rows show 数/現 with status badge, pill tabs filter, removed member shown on host roster');
})().catch(e=>{console.error(e);process.exitCode=1});
