import {JSDOM} from 'jsdom';import fs from 'fs';
const html=fs.readFileSync('index.html','utf8').replace(/<link[^>]*fonts[^>]*>/,'');
const dom=new JSDOM(html,{runScripts:'dangerously',url:'https://x.test/',beforeParse(w){
  w.claude={use:async n=>n==='sample'?Object.assign(async(p)=>({text:'Protamine binds heparin and neutralizes it.'}),{}):null};
}});
const w=dom.window,d=w.document;const errs=[];w.addEventListener('error',e=>errs.push(e.message));w.console.error=(...a)=>errs.push(a.join(' '));
const sl=ms=>new Promise(r=>setTimeout(r,ms));const $=id=>d.getElementById(id);
const R=w.__ra;
console.log('ytStart',R.ytStart('https://youtu.be/abcdefghijk?t=95'),R.ytStart('https://www.youtube.com/watch?v=abcdefghijk&t=1m30s'),R.ytStart('https://youtu.be/x'));
console.log('cmd',R.command(R.norm('new card')),R.command(R.norm('Add a card')),R.command(R.norm('skip')));
$('paste').value='Heparin antidote?\tProtamine sulfate\nLongest bone?\tFemur\nCardiac Q\tAnswer';
$('usePaste').click();
// tags filter
R.S.all.forEach((c,i)=>c.tags=i===2?'Cardio::Valves':'misc');
$('tagf').value='cardio';$('tagf').dispatchEvent(new w.Event('change'));console.log('tag filter ->',R.S.cards.length,R.S.cards[0].q);
$('tagf').value='';$('tagf').dispatchEvent(new w.Event('change'));$('size').value='20';$('size').dispatchEvent(new w.Event('change'));console.log('all ->',R.S.cards.length);
await sl(50);
$('big').click();await sl(30);$('wrong').click();await sl(300);console.log('explain:',$('explain').textContent,'| state',R.S.state);
// new card via form (no mic in jsdom)
$('newc').click();console.log('form open',!$('ncForm').hidden);$('ncQ').value='Sky color?';$('ncA').value='Blue';
$('ncForm').dispatchEvent(new w.Event('submit',{cancelable:true}));await sl(30);console.log('cards now',R.S.cards.length,'mine',R.S.mine.length);
$('drive').click();await sl(50);console.log('driving',d.body.className,$('drive').textContent);$('drive').click();await sl(20);console.log('driving off',d.body.className==='');
// fromRendered with cloze html
const x=R.fromRendered(5,'<style>.c{}</style>Naloxone reverses <span class=cloze data-cloze="opioids">[...]</span>','<style>.c{}</style>Naloxone reverses <span class=cloze>opioids</span><br>https://www.khanacademy.org/a','f1\x1ff2','D','t1');
console.log(JSON.stringify(x));
const y=R.fromRendered(6,'Q text','Q text<hr id=answer>The answer','', 'D','');console.log(y.a);
console.log('errors',errs);
