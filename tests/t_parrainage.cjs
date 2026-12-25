const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync('index.html','utf8');
const source=html.slice(html.indexOf('var _hcParrainageEnCours'),html.indexOf('async function submitRecontact'));
let n=0;function pass(label){n++;console.log('PASS - '+label);}
function fixture({save=async()=>({ok:true,code_parrainage:'HC123456789ABC'}),send=async()=>({status:200}),emailjs=true}={}){
 const ids=['parrainage-form','parrainage-submit','parr-prenom','parr-nom','parr-tel','parr-email','parr-filleul-prenom','parr-filleul-email','parr-num-client','parr-filleul-nom','parr-filleul-tel','parrainage-success-content','parr-code-affiche','parrainage-success','parr-mail-resultat'];
 const el=Object.fromEntries(ids.map(id=>[id,{value:'',style:{display:id==='parrainage-success'?'none':''},validity:{valid:true},disabled:false,textContent:'',innerHTML:''}]));
 Object.assign(el['parr-prenom'],{value:'Test'});el['parr-nom'].value='Fictif';el['parr-tel'].value='0600000000';el['parr-email'].value='parrain@example.invalid';el['parr-filleul-prenom'].value='<img src=x onerror=alert(1)>';el['parr-filleul-email'].value='filleul@example.invalid';el['parr-num-client'].value='HC-2026-1234';el['parr-filleul-nom'].value='Fictif';
 const writes=[],mails=[],notes=[];const win=emailjs?{emailjs:{send:async(...a)=>{mails.push(a[2]);return send(...a);}}}:{};
 const ctx={document:{getElementById:id=>el[id]},window:win,_hcNote:(...a)=>notes.push(a),Math,Promise};
 vm.createContext(ctx);vm.runInContext(source,ctx);ctx._hcParrainageEnregistrer=async(...a)=>{writes.push(a);return save(...a)};return{el,writes,mails,notes,run:()=>ctx.submitParrainage()};
}
(async()=>{
 let f=fixture({save:async()=>({error:'denied'})});await f.run();assert.equal(f.writes.length,1);assert.equal(f.mails.length,0);assert.equal(f.el['parrainage-success'].style.display,'none');assert.equal(f.el['parrainage-submit'].disabled,false);assert.match(f.notes.at(-1)[1],/n’a pas été confirmé/);pass('refus serveur : aucun succès ni e-mail');
 f=fixture({save:async()=>null});await f.run();assert.equal(f.mails.length,0);assert.equal(f.el['parrainage-form'].style.display,'');pass('réseau interrompu : aucune preuve de sauvegarde inventée');
 let resolve;f=fixture({save:()=>new Promise(r=>resolve=r)});const a=f.run();await f.run();assert.equal(f.writes.length,1);assert.equal(f.el['parrainage-submit'].disabled,true);assert.equal(f.mails.length,0);resolve({ok:true,code_parrainage:'HC123456789ABC'});await a;assert.equal(f.mails.length,2);assert.equal(f.el['parrainage-success'].style.display,'block');assert.equal(f.el['parr-code-affiche'].textContent,'HC123456789ABC');assert.match(f.el['parr-mail-resultat'].textContent,/réception n’a pas encore été vérifiée/);await f.run();assert.equal(f.writes.length,1);pass('double clic bloqué, sauvegarde puis deux tentatives e-mail');
 assert.ok(!f.el['parrainage-success-content'].innerHTML.includes('<img src=x'));pass('prénom hostile absent du HTML injecté');
 f=fixture({send:async(_,__,payload)=>{if(payload.email.startsWith('filleul'))throw Error('refus');return {status:200}}});await f.run();assert.match(f.el['parr-mail-resultat'].textContent,/envoi au filleul non confirmé/);assert.match(f.mails.find(m=>m.email.startsWith('parrain')).message,/parrainage est enregistré/);assert.doesNotMatch(f.mails.find(m=>m.email.startsWith('parrain')).message,/avons envoyé/);pass('échec partiel annoncé sincèrement');
 f=fixture({emailjs:false});await f.run();assert.match(f.el['parr-mail-resultat'].textContent,/e-mails ne sont pas confirmés/);assert.equal(f.writes.length,1);pass('prestataire absent : demande conservée, aucun faux envoi');
 f=fixture();f.el['parr-email'].validity.valid=false;await f.run();assert.equal(f.writes.length,0);pass('adresse invalide bloquée avant sauvegarde');
 assert.match(html,/200 points fidélité bonus/);assert.match(html,/première prestation de votre filleul est payée, terminée et validée par HelixCar/);assert.doesNotMatch(html,/dès validation de sa livraison/);f=fixture();await f.run();assert.match(f.mails.find(m=>m.email.startsWith('filleul')).message,/première prestation/);assert.match(f.mails.find(m=>m.email.startsWith('parrain')).message,/première prestation de votre filleul est payée, terminée et validée par HelixCar/);assert.match(f.mails.find(m=>m.email.startsWith('parrain')).message,/200 points bonus/);pass('parrainage générique, cohérent pour tous les types de prestation');
 console.log('=== '+n+' PASS / 0 FAIL ===');
})().catch(e=>{console.error(e);process.exitCode=1;});
