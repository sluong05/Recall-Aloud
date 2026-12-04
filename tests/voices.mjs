// Voice picker: ElevenLabs via personal key and via the /api proxy, fallback on failure, iPhone voices.
import {JSDOM} from 'jsdom';import fs from 'fs';
const html=fs.readFileSync('index.html','utf8').replace(/<link[^>]*fonts[^>]*>/,'');
const sl=ms=>new Promise(r=>setTimeout(r,ms));let fail=0;const ok=(c,m)=>{console.log((c?'PASS ':'FAIL ')+m);if(!c)fail++};
function page({url='https://recall.example/',el=true,native=false,seed={}}={}){const calls=[],posted=[];let W;
  const dom=new JSDOM(html,{runScripts:'dangerously',url,beforeParse(w){W=w;for(const[k,v]of Object.entries(seed))w.localStorage.setItem('ra:'+k,JSON.stringify(v));
    w.URL.createObjectURL=()=>'blob:x';w.URL.revokeObjectURL=()=>{};
    w.Audio=class{constructor(){this.src=''}play(){const s=this.src;setTimeout(()=>this.onended&&this.onended(),5);calls.push('play '+s.slice(0,10));return Promise.resolve()}pause(){}};
    w.fetch=async(u,o={})=>{calls.push((o.method||'GET')+' '+u);
      if(!el)return{ok:false,status:500,json:async()=>({}),blob:async()=>new w.Blob([])};
      if(String(u).includes('/voices'))return{ok:true,status:200,json:async()=>({voices:[{voice_id:'abcDEF123456',name:'Rachel',labels:{accent:'american',gender:'female'}}]})};
      return{ok:true,status:200,blob:async()=>new w.Blob(['mp3'])}};
    if(native)w.webkit={messageHandlers:{ra:{postMessage(m){posted.push(m);if(m.type==='voices')setTimeout(()=>W.__raNative.voices([{id:'com.apple.voice.enhanced.en-US.Zoe',name:'Zoe (en-US)',q:'enhanced'}]),1);if(m.type==='speak')setTimeout(()=>W.__raNative.done(m.id),1)}}}};
  }});return{w:dom.window,d:dom.window.document,calls,posted}}

// 1. Personal key: voices load from ElevenLabs directly, speech goes to ElevenLabs
{const{w,d,calls}=page({seed:{elKey:'sk_test'}});await sl(50);
 const opts=[...d.querySelectorAll('#voiceSel option')].map(o=>o.value);ok(opts.includes('el:abcDEF123456'),'key: ElevenLabs voice listed');
 ok(calls.some(c=>c.startsWith('GET https://api.elevenlabs.io/v2/voices')),'key: voices fetched from api.elevenlabs.io/v2/voices');
 const sel=d.getElementById('voiceSel');sel.value='el:abcDEF123456';sel.dispatchEvent(new w.Event('change'));
 d.getElementById('voiceTest').click();await sl(50);
 ok(calls.some(c=>c.startsWith('POST https://api.elevenlabs.io/v1/text-to-speech/abcDEF123456')),'key: test voice spoke through ElevenLabs');
 ok(calls.some(c=>c.startsWith('play blob')),'key: audio played');
 d.getElementById('paste').value='Q1\tA1';d.getElementById('usePaste').click();d.getElementById('big').click();await sl(80);
 const n=calls.filter(c=>c.includes('text-to-speech')).length;d.getElementById('repeat').click();await sl(80);
 ok(calls.filter(c=>c.includes('text-to-speech')).length===n,'key: repeated line served from cache (no extra credits)')}
// 2. No key on a Vercel deployment: uses /api proxy
{const{w,d,calls}=page();await sl(50);ok(calls.includes('GET /api/voices'),'proxy: voices fetched from /api/voices');
 const sel=d.getElementById('voiceSel');sel.value='el:abcDEF123456';sel.dispatchEvent(new w.Event('change'));d.getElementById('voiceTest').click();await sl(50);
 ok(calls.includes('POST /api/tts'),'proxy: speech via /api/tts (key stays on server)')}
// 3. ElevenLabs down: falls back without breaking
{const{w,d,calls}=page({el:false,seed:{elKey:'sk_test',voice:'el:abcDEF123456'}});await sl(50);
 d.getElementById('voiceTest').click();await sl(50);ok(/ElevenLabs failed|Could not load/.test(d.getElementById('voiceNote').textContent),'fallback: user told, default voice used')}
// 4. iPhone app: native voices listed and passed to native speak
{const{w,d,posted}=page({url:'file:///app/index.html',native:true});await sl(50);
 const opts=[...d.querySelectorAll('#voiceSel option')].map(o=>o.textContent);ok(opts.some(t=>t.includes('Zoe')&&t.includes('Enhanced')),'iOS: phone voices listed');
 const sel=d.getElementById('voiceSel');sel.value='ios:com.apple.voice.enhanced.en-US.Zoe';sel.dispatchEvent(new w.Event('change'));d.getElementById('voiceTest').click();await sl(30);
 ok(posted.some(m=>m.type==='speak'&&m.voice==='com.apple.voice.enhanced.en-US.Zoe'),'iOS: chosen voice sent to native speech');
 ok(d.getElementById('elRow').hidden===false,'iOS: ElevenLabs key field available')}
process.exit(fail?1:0);
