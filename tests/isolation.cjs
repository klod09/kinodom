const fs=require('node:fs/promises'),path=require('node:path'),assert=require('node:assert/strict');
const {chromium}=require(path.join(process.env.KINODOM_RUNTIME_MODULES,'playwright'));
(async()=>{
 const browser=await chromium.launch({headless:true,executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe'});
 try {
 const p=await browser.newPage(),requests=[];
 await p.route('http://kinodom.local/**',async r=>{const name=new URL(r.request().url()).pathname;if(name==='/harness')return r.fulfill({contentType:'text/html',body:'<!doctype html><title>Isolation test</title>'});return r.fulfill({contentType:'text/javascript',body:await fs.readFile(path.join(__dirname,'../dist',name.slice(1)))});});
 await p.route('https://*.supabase.co/**',async r=>{const u=r.request().url();requests.push(u);if(u.includes('grant_type=password'))return r.fulfill({contentType:'application/json',body:JSON.stringify({access_token:'test-only',refresh_token:'test-refresh',expires_in:3600,user:{id:'new-user',email:'test@example.invalid'}})});return r.fulfill({contentType:'application/json',body:u.includes('kinodom_members')?'[]':'{}'});});
 await p.goto('http://kinodom.local/harness');await p.addScriptTag({url:'/config.js'});
 const result=await p.evaluate(async()=>{
 localStorage.setItem('kinodom-session',JSON.stringify({access_token:'legacy-untouched',user:{id:'old-user'}}));
 localStorage.setItem('kinodom-settings',JSON.stringify({room:{id:'old-room',slot:1},viewer:1}));
 await new Promise((ok,no)=>{const r=indexedDB.open('kinodom-v1',1);r.onupgradeneeded=()=>{r.result.createObjectStore('events',{keyPath:'id'});r.result.createObjectStore('images');};r.onerror=()=>no(r.error);r.onsuccess=()=>{const db=r.result,t=db.transaction('events','readwrite'),os=t.objectStore('events');for(const [id,slot,field,value] of [['m',null,'meta',{title:'Preserved movie',type:'movie'}],['a',1,'rating',9],['b',0,'rating',7]])os.put({id,scope:'old-room',entity:'movie1',slot,field,value,at:100,synced:true});t.oncomplete=()=>{db.close();ok()};};});
 const s=await import('/store.js');await s.init();const c=await import('/cloud.js');
 const before={events:s.getEvents().map(e=>({slot:e.slot,field:e.field,value:e.value,scope:e.scope})),room:s.settings.room,signedIn:c.signedIn(),legacy:localStorage.getItem('kinodom-session')};
 await s.init();before.countAfterSecondInit=s.getEvents().length;
 await s.switchRoom({id:'new-room',slot:0},{copy:true});
 const copied=s.getEvents().map(e=>({slot:e.slot,field:e.field,value:e.value}));
 await c.login('test@example.invalid','fake-test-password');await c.logout();
 return {before,copied,backend:window.KINODOM_CONFIG.supabaseUrl,legacyAfter:localStorage.getItem('kinodom-session'),newSessionAfter:localStorage.getItem('kinodom-session@'+window.KINODOM_CONFIG.supabaseUrl)};
 });
 assert.equal(result.before.signedIn,false);assert.equal(result.before.room,null);assert.equal(result.before.events.length,3);assert.equal(result.before.countAfterSecondInit,3);assert(result.before.events.every(e=>e.scope==='local'));
 assert.equal(result.copied.length,2);assert.equal(result.copied.find(e=>e.field==='rating').value,9);assert.equal(result.copied.find(e=>e.field==='rating').slot,0);
 assert.equal(result.before.legacy,result.legacyAfter);assert.equal(result.newSessionAfter,null);assert(requests.every(u=>u.startsWith('https://pgjzqyvdbljbdxnjwwfc.supabase.co/')));assert(requests.some(u=>u.endsWith('/logout?scope=local')));
 console.log('PASS: old session untouched, old room records preserved once, personal progress remapped correctly, all auth calls use isolated project, logout affects current session only.');
 } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
