/* Render into a separate directory for review. Run on a remote Mac with Playwright.
   node design/tools/render-avatar-boards.cjs output [platform/screen ...] */
const {chromium}=require('playwright');
const {join,resolve,dirname}=require('node:path');
const {pathToFileURL}=require('node:url');
const {mkdir}=require('node:fs/promises');
const assert=require('node:assert/strict');

const root=resolve(__dirname,'..');
const output=process.argv[2];
if(!output)throw Error('Choose a directory for the new exports.');
const defaults={
 iphone:['mvp-inbox','mvp-contacts','mvp-person','mvp-draft','mvp-contact-links','mvp-messages','mvp-identity-card'],
 ipad:['chat','contacts','contacts-detail'],
 macos:['chat','contacts','contacts-detail'],
 duo:['chats','contacts-cover','cover-card']
};
const files={iphone:'iOS',ipad:'iPadOS',macos:'macOS',duo:'iPhone-Duo'};
const requests=process.argv.slice(3);
const screens=requests.length?requests:Object.entries(defaults).flatMap(([platform,list])=>list.map(id=>platform+'/'+id));
const formats={landscape:[1194,834],portrait:[834,1194],compact:[510,744]};

/** Use a fixed viewport, the reference's own board mode and its native export scale. */
async function capture(page,platform,id,theme,scheme){
 const url=pathToFileURL(join(root,'MagHop-'+files[platform]+'.html'));
 const style=theme+'-'+scheme;
 const phone=platform==='iphone',pad=platform==='ipad',mac=platform==='macos';
 const params={theme,scheme,...(phone?{sheet:id}:{screen:id,board:'1'})};
 url.search=new URLSearchParams(params);
 const [width,height]=phone?[3600,844]:pad?formats.landscape:mac?[1336,822]:[1024,1024];
 await page.setViewportSize({width,height});
 await page.goto(url.href);
 if(mac){
  await page.addStyleTag({content:'#reference{display:none!important}*{transition:none!important;animation:none!important;caret-color:transparent!important;scrollbar-width:none!important}*:focus{outline:none!important}'});
 }
 if(pad){
  const [width,height]=formats[await page.getAttribute('html','data-layout')]||formats.landscape;
  await page.setViewportSize({width,height});
 }
 const target=page.locator(phone?'.exportnode .sheet':pad?'#screen':mac?'#stage':'#duo-screen');
 await target.waitFor({timeout:5000});
 if(!phone)assert.equal(await page.evaluate(()=>new URL(location.href).searchParams.get('screen')),id);
 await page.evaluate(async()=>{
  await document.fonts.ready;
  await Promise.all([...document.images].filter(el=>el.offsetWidth).map(el=>el.decode()));
  await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
 });
 const relative=phone?join('mockups',theme==='glass'?'glass':'',id+'-'+scheme+'.png'):join(platform,'boards',style,id+'.png');
 const path=join(output,relative);
 await mkdir(dirname(path),{recursive:true});
 await target.screenshot({path,animations:'disabled'});
 console.log(relative);
}

/** Keep all appearances independent so one sample cannot share a selected contact with another. */
async function main(){
 const browser=await chromium.launch();
 const errors=[];
 try{
  for(const [platform,file] of Object.entries(files)){
   const list=screens.filter(key=>key.startsWith(platform+'/')).map(key=>key.split('/')[1]);
   if(!list.length)continue;
   const page=await browser.newPage({deviceScaleFactor:platform==='duo'?3:1,reducedMotion:'reduce'});
   page.on('pageerror',err=>errors.push(file+' '+err.message));
   for(const id of list){
    assert.match(id,/^[a-z0-9-]+$/i);
    for(const theme of ['pop','glass'])for(const scheme of ['light','dark']){
     await capture(page,platform,id,theme,scheme);
     assert.deepEqual(errors,[]);
    }
   }
   await page.close();
  }
 }finally{await browser.close()}
}
main().catch(error=>{console.error(error);process.exitCode=1});
