const fs=require('node:fs'),path=require('node:path');
const modules=process.env.KINODOM_RUNTIME_MODULES;
if(!modules)throw Error('Укажите KINODOM_RUNTIME_MODULES с установленным sharp');
const sharp=require(path.join(modules,'sharp'));
const base=path.join(__dirname,'../dist');
(async()=>{for(const size of [192,512])await sharp(fs.readFileSync(path.join(base,'icon.svg'))).resize(size,size).png().toFile(path.join(base,`icon-${size}.png`));console.log('Иконки готовы')})();
