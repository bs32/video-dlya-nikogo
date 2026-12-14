/* Synthetic browser only. Never accesses a real profile or browser. */
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),crypto=require('node:crypto'),path=require('node:path');
const root=path.join(__dirname,'..');
const manifest=JSON.parse(fs.readFileSync(path.join(root,'extension/chromium/manifest.json')));
const id=[...crypto.createHash('sha256').update(Buffer.from(manifest.key,'base64')).digest().subarray(0,16)].map(b=>(b>>4).toString(16)+(b&15).toString(16)).join('').replace(/[0-9a-f]/g,c=>String.fromCharCode(97+parseInt(c,16)));
assert.equal(id,'jckanmfdjcpkccecopjnpclnagclkebd');
assert(!manifest.background&&!manifest.content_scripts&&!manifest.host_permissions);
async function scenario({allow=true,changed=false,checked=true,partitioned=false}={}){
  const elements={},calls=[];let queries=0;
  for(const key of ['status','consent','send','ping','site'])elements[key]={checked:false,disabled:true,textContent:'',events:{},addEventListener(e,fn){this.events[e]=fn;}};
  const api={tabs:{query:async()=>[{id:1,url:`https://www.media.example.org/${changed&&queries++?'changed':'watch'}`,title:'Тест\n100%',cookieStoreId:'store-1'}]},permissions:{request:async q=>{calls.push(['permission',q]);return allow;},remove:async q=>calls.push(['remove',q])},cookies:{getAll:async q=>{calls.push(['cookies',q]);return [{domain:'.media.example.org',name:'TEST',value:'SYNTHETIC',path:'/',secure:true,httpOnly:true,hostOnly:false,...(partitioned?{partitionKey:{topLevelSite:'https://example.net'}}:{})}];}},runtime:{sendNativeMessage:async(host,packet)=>{calls.push(['native',host,packet]);return {ok:true,message:'OK'};}}};
  vm.runInNewContext(fs.readFileSync(path.join(root,'extension/popup.js'),'utf8'),{chrome:api,URL,document:{getElementById:key=>elements[key]}});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(calls.length,0,'Opening popup accessed cookies/native host');
  elements.consent.checked=checked;
  const pending=elements.send.events.click();
  if(checked)assert.equal(calls[0][0],'permission','Permission request lost direct click gesture');
  await pending;return {calls,elements};
}
(async()=>{
  let r=await scenario({checked:false});assert.equal(r.calls.length,0);
  r=await scenario({allow:false});assert(!r.calls.some(c=>c[0]==='cookies'||c[0]==='native'));
  r=await scenario({changed:true});assert(!r.calls.some(c=>c[0]==='cookies'||c[0]==='native'));
  r=await scenario({partitioned:true});assert(!r.calls.some(c=>c[0]==='native'));
  r=await scenario();assert.deepEqual(r.calls.map(c=>c[0]),['permission','cookies','native','remove']);
  assert.equal(r.calls[1][1].url,'https://www.media.example.org/watch');assert.equal(r.calls[1][1].storeId,'store-1');
  assert.equal(r.calls[2][1],'org.logseer.video');assert.equal(r.calls[2][2].title,'Тест 100%');assert.equal(r.calls[2][2].cookies[0].value,'SYNTHETIC');
  assert(!r.elements.consent.checked);assert.deepEqual(Array.from(r.calls[0][1].origins),['https://www.media.example.org/*','https://media.example.org/*']);
  console.log('PASS stable extension identity, no startup access, consent/permission refusal, changed page, site/store scope, native transfer and permission release');
})().catch(error=>{console.error(error);process.exitCode=1;});
