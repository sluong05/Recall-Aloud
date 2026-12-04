import {JSDOM} from 'jsdom';import fs from 'fs';
const html=fs.readFileSync('index.html','utf8').replace(/<link[^>]*fonts[^>]*>/,'');
const dom=new JSDOM(html,{runScripts:'dangerously',url:'https://x.test/'});const w=dom.window,d=w.document;const errs=[];w.addEventListener('error',e=>errs.push(e.message));
d.getElementById('sample').click();console.log(d.getElementById('q').textContent);
const {grade}=w.__ra;for(const [s,a] of [['seven','7'],['eight legs','8'],['a cow','Cow'],['washington dc','Washington D.C. / Washington'],['twenty four','24'],['an apple','Apple'],['a mouse','Mice / Mouse'],['ten','10'],['java script','JavaScript / Java script'],['javascript','JavaScript / Java script'],['khan academy','Khan Academy'],['red','Blue'],['six','7'],['python','JavaScript / Java script']]) console.log(a.padEnd(28),s.padEnd(16),grade(s,a).toFixed(2));
console.log(errs);
for(const [s,a] of [['twenty four','24'],['one hundred','100'],['sixty to one hundred beats','60 to 100 beats per minute'],['two hundred five','205'],['five','5'],['twenty','24']]) console.log('N',a.padEnd(28),s.padEnd(28),grade(s,a).toFixed(2));
