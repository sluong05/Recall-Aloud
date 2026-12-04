// Imports a real .apkg (new zstd format) using only the bundled vendor/ libraries (CDN blocked).
// Run from the repo root with a fixture path: node tests/apkg-offline.mjs path/to/deck.apkg
import {JSDOM} from 'jsdom';import fs from 'fs';
const file=process.argv[2];if(!file){console.log('usage: node tests/apkg-offline.mjs deck.apkg');process.exit(1)}
const keep=setInterval(()=>{},100);
const html=fs.readFileSync('index.html','utf8').replace(/<link[^>]*fonts[^>]*>/,'').replace(/https:\/\/cdn[^'"]+/g,'https://blocked.invalid/x.js');
const dom=new JSDOM(html,{runScripts:'dangerously',resources:'usable',url:'file://'+process.cwd()+'/index.html',
  beforeParse(w){w.setImmediate=(f,...a)=>setTimeout(()=>f(...a),0)}}); // jsdom doesn't deliver JSZip's postMessage-based setImmediate; browsers do
const w=dom.window;await new Promise(r=>setTimeout(r,300));const t0=Date.now();
const res=await Promise.race([w.__ra.readApkg(new w.Uint8Array(fs.readFileSync(file))).then(it=>'OK '+it.length+' cards: '+it.map(c=>c.q+' => '+c.a).join(' | '),e=>'ERR '+e),new Promise(r=>setTimeout(()=>r('TIMEOUT'),20000))]);
console.log(res,'('+(Date.now()-t0)+' ms)');clearInterval(keep);process.exit(res.startsWith('OK')?0:1);
