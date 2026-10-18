const fs=require('node:fs');let s=fs.readFileSync('dist/catalog.js','utf8');
s=s.replace("headers.Authorization='Bearer '+settings.tmdbToken;", "const credential=settings.tmdbToken.trim();if(/^[a-f0-9]{32}$/i.test(credential))query.set('api_key',credential);else headers.Authorization='Bearer '+credential;");
fs.writeFileSync('dist/catalog.js',s);
s=fs.readFileSync('dist/app.js','utf8').replaceAll('API Read Access Token','API Key или Read Access Token').replaceAll('Вставьте токен TMDB','Вставьте ключ или токен TMDB').replaceAll('Вставьте API Read Access Token','Вставьте API Key или Read Access Token').replace('Версия 1.3','Версия 1.3.1');s=s.replace('можно указать Read Access Token прямо на этом устройстве','можно указать API Key или Read Access Token прямо на этом устройстве');fs.writeFileSync('dist/app.js',s);
s=fs.readFileSync('dist/sw.js','utf8').replace('kinodom-shell-1.3.0-email-invites','kinodom-shell-1.3.1-catalog-key');fs.writeFileSync('dist/sw.js',s);
s=fs.readFileSync('README_RU.md','utf8').replace('вставить **Read Access Token**, а не короткий API key','вставить **API Key (32 символа) или Read Access Token**');fs.writeFileSync('README_RU.md',s);
const p=JSON.parse(fs.readFileSync('package.json','utf8'));p.version='1.3.1';fs.writeFileSync('package.json',JSON.stringify(p,null,2)+'\n');
