// Vercel functions: guard rails and request shape (ElevenLabs mocked).
process.env.ELEVENLABS_API_KEY='sk_server';
let last;globalThis.fetch=async(u,o)=>{last={u,o};return{ok:true,status:200,json:async()=>({voices:[{voice_id:'v1',name:'Rachel',labels:{},samples:[1]}]}),arrayBuffer:async()=>new ArrayBuffer(3)}};
const {default:tts}=await import('../api/tts.js');const {default:voices}=await import('../api/voices.js');
const res=()=>{const r={code:0,h:{},body:null,status(c){r.code=c;return r},json(b){r.body=b;return r},send(b){r.body=b;return r},setHeader(k,v){r.h[k]=v}};return r};
const req=(o)=>({method:'POST',headers:{host:'ra.vercel.app',origin:'https://ra.vercel.app'},body:{text:'Hello',voice_id:'abcDEF123456'},...o});
let fail=0;const ok=(c,m)=>{console.log((c?'PASS ':'FAIL ')+m);if(!c)fail++};
let r=res();await tts(req({}),r);ok(r.code===200&&r.h['Content-Type']==='audio/mpeg','tts: returns audio');
ok(last.u.includes('/v1/text-to-speech/abcDEF123456')&&last.o.headers['xi-api-key']==='sk_server'&&JSON.parse(last.o.body).model_id==='eleven_flash_v2_5','tts: server key + flash model used');
r=res();await tts(req({headers:{host:'ra.vercel.app',origin:'https://evil.com'}}),r);ok(r.code===403,'tts: other websites blocked');
r=res();await tts(req({body:{text:'x'.repeat(601),voice_id:'abcDEF123456'}}),r);ok(r.code===400,'tts: over-long text rejected');
r=res();await tts(req({body:{text:'hi',voice_id:'../../v1/user'}}),r);ok(r.code===400,'tts: bad voice id rejected');
r=res();await voices(req({method:'GET'}),r);ok(r.code===200&&r.body.voices[0].name==='Rachel'&&!('samples' in r.body.voices[0]),'voices: trimmed list');
process.exit(fail?1:0);
