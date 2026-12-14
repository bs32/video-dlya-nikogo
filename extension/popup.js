/* No content scripts, background cookie collection, storage or external server. */
const api = globalThis.browser || globalThis.chrome;
const host = 'org.logseer.video';
const status = document.getElementById('status');
const consent = document.getElementById('consent');
const send = document.getElementById('send');
let current;
async function selectedTab() {
  const [tab] = await api.tabs.query({active:true,currentWindow:true});
  const url = new URL(tab.url);
  if(url.protocol!=='https:' || url.username || url.password) throw new Error('Откройте обычную HTTPS-страницу ролика.');
  url.hash='';
  return {tab,url};
}
async function ping() {
  try { const reply=await api.runtime.sendNativeMessage(host,{version:1,action:'ping'}); status.textContent=reply.message; }
  catch { status.textContent='Связь не настроена. Откройте приложение → «Расширение» → выберите браузер → «Подготовить». Приложение должно оставаться открытым.'; }
}
consent.addEventListener('change',()=>{send.disabled=!consent.checked || !current;});
document.getElementById('ping').addEventListener('click',ping);
send.addEventListener('click',async()=>{
  if(!consent.checked || !current)return;
  send.disabled=true;
  const origins=[`https://${current.url.hostname}/*`];
  if(current.url.hostname.startsWith('www.'))origins.push(`https://${current.url.hostname.slice(4)}/*`);
  try {
    // Start the permission request directly in the click's user gesture.
    const permission=api.permissions.request({origins});
    if(!await permission)throw new Error('Доступ к текущему сайту не разрешён. Передача отменена.');
    const now=await selectedTab();
    if(!current || now.tab.id!==current.tab.id || now.url.href!==current.url.href) throw new Error('Страница изменилась. Откройте расширение заново.');
    const query={url:now.url.href};
    if(now.tab.cookieStoreId)query.storeId=now.tab.cookieStoreId;
    const cookies=await api.cookies.getAll(query);
    if(cookies.length>512)throw new Error('Слишком много cookies для одной передачи.');
    const packet={version:1,action:'session',url:now.url.href,title:(now.tab.title||'').replace(/[\r\n\t\0]/g,' ').slice(0,2048),cookies:cookies.filter(c=>!c.partitionKey).map(c=>({domain:c.domain,name:c.name,value:c.value,path:c.path,secure:c.secure,httpOnly:c.httpOnly,hostOnly:c.hostOnly,expirationDate:c.expirationDate??null}))};
    if(!packet.cookies.length)throw new Error('Для этой страницы нет доступного сеанса. Войдите в аккаунт сайта самостоятельно.');
    const reply=await api.runtime.sendNativeMessage(host,packet);
    status.textContent=reply.message;
    consent.checked=false;
  } catch(error) { status.textContent=error instanceof Error && !/native|host/i.test(error.message)?error.message:'Не удалось связаться с приложением. Проверьте настройку модуля и оставьте приложение открытым.'; }
  finally { try{await api.permissions.remove({origins});}catch{} send.disabled=!consent.checked; }
});
selectedTab().then(value=>{current=value;document.getElementById('site').textContent=value.url.hostname;}).catch(error=>{document.getElementById('site').textContent=error.message;});
