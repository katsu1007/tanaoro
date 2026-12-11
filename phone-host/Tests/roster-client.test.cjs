const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../web/index.html'),'utf8');
assert.doesNotMatch(html,/見本ボルト|見本ナット|見本ワッシャー|TANAORO-DEMO/);
const el=new Map(),get=id=>{if(!el.has(id))el.set(id,{});return el.get(id)};
const window={};
const people=[{rev:0,qty:[],done:false},{rev:0,qty:[],done:false},{rev:1,qty:[],done:true}];
vm.runInNewContext(html.match(/<script>([\s\S]+)<\/script>/)[1],{window,document:{getElementById:get},sessionStorage:{getItem(){},setItem(){}},localStorage:{getItem(){},setItem(){}},setInterval(){},addEventListener(){},setTimeout,clearTimeout,AbortController,fetch:async()=>({status:200,ok:true,json:async()=>({who:2,people,joined:[true,false,true],products:[],locked:false,left:0,totals:[]})})});
(async()=>{await window.tanaJoinHost('12345678123456781234567812345678');assert.match(get('role').textContent,/担当C/);assert.match(get('roster').textContent,/担当B：招待中/);assert.match(get('roster').textContent,/担当C：完了/);assert.equal(get('empty').hidden,false);assert.equal(get('scanbox').hidden,true);assert.equal(get('done').disabled,true);console.log('PASS: third participant and empty catalog')})().catch(e=>{console.error(e);process.exitCode=1});
