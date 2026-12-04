// Voice picker: natural on-device voices (Kokoro, mocked worker), fallback, caching, iPhone voices, no ElevenLabs left.
import {JSDOM} from 'jsdom';import fs from 'fs';
const html=fs.readFileSync('index.html','utf8').replace(/<link[^>]*fonts[^>]*>/,'');
const sl=ms=>new Promise(r=>setTimeout(r,ms));let fail=0;const ok=(c,m)=>{console.log((c?'PASS ':'FAIL ')+m);if(!c)fail++};
function page({url='https://recall.example/',kk='ok',native=false,seed={}}={}){const log=[],posted=[],fetches=[];let W;
  const dom=new JSDOM(html,{runScripts:'dangerously',url,beforeParse(w){W=w;for(const[k,v]of Object.entries(seed))w.localStorage.setItem('ra:'+k,JSON.stringify(v));
    w.URL.createObjectURL=()=>'blob:x';w.URL.revokeObjectURL=()=>{};w.WebAssembly=globalThis.WebAssembly;
    w.fetch=async u=>{fetches.push(String(u));return{ok:false,status:404,json:async()=>({})}};
    w.Audio=class{constructor(){this.src=''}play(){const s=this.src;if(s.startsWith('blob'))log.push('play');setTimeout(()=>this.onended&&this.onended(),5);return Promise.resolve()}pause(){}};
    w.Worker=class{constructor(){log.push('worker')}postMessage(m){setTimeout(()=>{
      if(kk==='fail')return this.onmessage({data:{type:'error',msg:'model download blocked'}});
      if(m.type==='load'){this.onmessage({data:{type:'progress',file:'model.onnx',loaded:50,total:100}});setTimeout(()=>this.onmessage({data:{type:'ready'}}),5)}
      if(m.type==='gen'){log.push('gen:'+m.voice+':'+m.text.slice(0,24));this.onmessage({data:{type:'audio',id:m.id,pcm:new Float32Array(240),sr:24000}})}},3)}};
    if(native)w.webkit={messageHandlers:{ra:{postMessage(m){posted.push(m);if(m.type==='voices')setTimeout(()=>W.__raNative.voices([{id:'com.apple.voice.enhanced.en-US.Zoe',name:'Zoe (en-US)',q:'enhanced'}]),1);if(m.type==='speak')setTimeout(()=>W.__raNative.done(m.id),1)}}}};
  }});return{w:dom.window,d:dom.window.document,log,posted,fetches}}
const pick=(w,d,v)=>{const s=d.getElementById('voiceSel');s.value=v;s.dispatchEvent(new w.Event('change'))};

{const{w,d,log,fetches}=page();await sl(30);
 const opts=[...d.querySelectorAll('#voiceSel option')].map(o=>o.value+'|'+o.textContent);
 ok(opts.some(o=>o.startsWith('kk:af_heart|Heart')),'natural voices listed (Heart first)');ok(opts.filter(o=>o.startsWith('kk:')).length===13,'13 good-quality natural voices');
 ok(!/elevenlabs/i.test(d.body.innerHTML)&&!fetches.some(f=>/elevenlabs|\/api\//.test(f)),'no ElevenLabs UI or calls left');
 pick(w,d,'kk:bf_emma');await sl(40);ok(/ready/.test(d.getElementById('voiceNote').textContent),'model downloads once, shows ready');
 d.getElementById('voiceTest').click();await sl(60);ok(log.includes('gen:bf_emma:Hi! This is how I will r')&&log.includes('play'),'test line made on-device in the chosen voice and played');
 d.getElementById('paste').value='Heparin antidote?\tProtamine sulfate';d.getElementById('usePaste').click();d.getElementById('big').click();await sl(120);
 ok(log.some(l=>l.startsWith('gen:bf_emma:Not quite. The answer'))&&log.some(l=>l.startsWith('gen:bf_emma:Correct.')),'answer lines pre-made while you think (no wait after grading)');
 const n=log.filter(l=>l.startsWith('gen:')).length;d.getElementById('repeat').click();await sl(60);ok(log.filter(l=>l.startsWith('gen:')).length===n,'repeat reuses cached audio');
 ok(log.filter(l=>l==='worker').length===1,'one model worker for the whole session')}
{const{w,d}=page({kk:'fail',seed:{voice:'kk:af_heart'}});await sl(40);d.getElementById('voiceTest').click();await sl(40);
 ok(/couldn't load/i.test(d.getElementById('voiceNote').textContent),'model blocked: user told, default voice used')}
{const{w,d,posted}=page({url:'file:///app/index.html',native:true});await sl(30);
 const opts=[...d.querySelectorAll('#voiceSel option')].map(o=>o.textContent);ok(opts.some(t=>t.includes('Zoe')&&t.includes('Enhanced')),'iOS: phone voices listed');
 pick(w,d,'ios:com.apple.voice.enhanced.en-US.Zoe');d.getElementById('voiceTest').click();await sl(30);
 ok(posted.some(m=>m.type==='speak'&&m.voice==='com.apple.voice.enhanced.en-US.Zoe'),'iOS: chosen voice sent to native speech')}
process.exit(fail?1:0);
