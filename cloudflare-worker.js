// Независимое размещение в Cloudflare Workers: статические файлы из dist.
export default {
 async fetch(request,env){
  const u=new URL(request.url),prefix='/api/tmdb/';
  if(u.pathname.startsWith(prefix)){
   if(request.method!=='GET')return new Response('Method not allowed',{status:405});
   if(!env.TMDB_READ_TOKEN)return Response.json({error:'Настройте секрет TMDB_READ_TOKEN'},{status:503});
   const p=u.pathname.slice(prefix.length);
   if(!/^(search\/(multi|movie|tv)|discover\/(movie|tv)|(movie|tv)\/\d+(\/(recommendations|watch\/providers|season\/\d+))?)$/.test(p))return new Response('Bad request',{status:400});
   const url=new URL('https://api.themoviedb.org/3/'+p);url.search=u.search;url.searchParams.set('include_adult','false');
   try{const r=await fetch(url,{headers:{Authorization:'Bearer '+env.TMDB_READ_TOKEN},cf:{cacheTtl:300,cacheEverything:true}});return new Response(r.body,{status:r.status,headers:{'Content-Type':'application/json','Cache-Control':'private, max-age=300','X-Content-Type-Options':'nosniff'}});}catch{return Response.json({error:'Каталог недоступен'},{status:502});}
  }
  return env.ASSETS.fetch(request);
 }
};
