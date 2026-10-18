// Uses the caller's verified session and public project key. No service_role key.
export function createHandler(env, send=fetch) {
 const site='https://holy-truth-7a58.mara-krg.workers.dev';
 return async req=>{
 const origin=req.headers.get('origin');
 const cors={'Access-Control-Allow-Origin':site,'Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin','Content-Type':'application/json'};
 const reply=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
 if(origin&&origin!==site)return reply({message:'Недопустимый адрес приложения'},403);
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:cors});
 if(req.method!=='POST')return reply({message:'Метод не поддерживается'},405);
 const auth=req.headers.get('authorization');
 if(!auth?.startsWith('Bearer '))return reply({message:'Сначала войдите в аккаунт'},401);
 const url=env('SUPABASE_URL'),key=env('SUPABASE_ANON_KEY');
 if(!url||!key)return reply({message:'Отправка приглашений не настроена'},503);
 const headers={apikey:key,Authorization:auth,'Content-Type':'application/json'};
 let invitation;
 async function rpc(name,body){const r=await send(url+'/rest/v1/rpc/'+name,{method:'POST',headers,body:JSON.stringify(body),signal:AbortSignal.timeout(20000)});let data={};try{data=await r.json()}catch{}if(!r.ok)throw Error(data?.message||'Не удалось подготовить приглашение');return data;}
 try{
 const verified=await send(url+'/auth/v1/user',{headers,signal:AbortSignal.timeout(20000)});
 if(!verified.ok)return reply({message:'Сессия истекла. Войдите ещё раз'},401);
 const user=await verified.json();if(!user.email_confirmed_at)return reply({message:'Сначала подтвердите свою почту'},403);
 const raw=await req.text();if(raw.length>4096)return reply({message:'Слишком большой запрос'},413);
 let body;try{body=JSON.parse(raw)}catch{return reply({message:'Некорректный запрос'},400)}
 const email=String(body.email||'').trim().toLowerCase();if(email.length>254||!/^\S+@[^\s@]+\.[^\s@]+$/.test(email))return reply({message:'Проверьте адрес почты'},400);
 invitation=await rpc('kinodom_prepare_email_invite',{invitee_email:email});
 const response=await send(url+'/auth/v1/otp?redirect_to='+encodeURIComponent(site+'/'),{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({email:invitation.email,create_user:true}),signal:AbortSignal.timeout(20000)});
 if(!response.ok){await rpc('kinodom_mark_email_invite',{invitation_id:invitation.id,delivered:false});let data={};try{data=await response.json()}catch{}const reason=String(data.msg||data.message||'');const message=/not authorized|only.*team/i.test(reason)?'Приглашение сохранено, но почтовый сервис Supabase не разрешил отправку на этот адрес. Для отправки нужен собственный SMTP. Можно войти с приглашённой почтой и принять приглашение в приложении.':/rate|too many|security purposes/i.test(reason)?'Приглашение сохранено, но достигнут лимит писем. Подождите и повторите отправку. Можно войти с приглашённой почтой и принять приглашение в приложении.':'Приглашение сохранено, но письмо отправить не удалось. Попробуйте позже или войдите с приглашённой почтой и примите приглашение в приложении.';
 return reply({message,invite_saved:true},response.status===429?429:502);}
 await rpc('kinodom_mark_email_invite',{invitation_id:invitation.id,delivered:true});
 return reply({email:invitation.email,message:'Письмо отправлено. Откройте ссылку из письма и подтвердите присоединение.'});
 }catch(e){if(invitation)try{await rpc('kinodom_mark_email_invite',{invitation_id:invitation.id,delivered:false})}catch{}return reply({message:e.name==='TimeoutError'?'Сервер не ответил. Проверьте приглашение и попробуйте позже.':e.message||'Не удалось отправить приглашение'},400);}
 };
}
if(typeof Deno!=='undefined')Deno.serve(createHandler(name=>Deno.env.get(name)));
