import assert from 'node:assert/strict';
import {renderEvent,processOne} from '../supabase/functions/helixcar-candidature-mails-qa-v193/mail-worker.mjs';
const id='11111111-1111-4111-8111-111111111111', claim='22222222-2222-4222-8222-222222222222',provider='33333333-3333-4333-8333-333333333333',host='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app',e={id,claim_token:claim,recette:true,template_id:'application_admin',reference:'PART-0050',prenom:'Camille',activite:'convoyage'};
let count=0; const ok=(x)=>{assert.ok(x);count++};
const a=renderEvent(e);
ok(a.text.includes('https://'+host+'/index.html?connexion=1&candidature_admin=PART-0050'));ok(a.html.includes('candidature_admin=PART-0050'));ok(a.to.length===1);ok(a.to[0].includes('qa-mail-v44'));ok(a.subject.includes('PART-0050'));ok(!a.text.includes('/dashboard.html'));
const p=renderEvent({...e,template_id:'application_partner'});ok(p.text.includes('Nous avons bien reçu votre dossier'));ok(!p.text.includes('/dashboard.html'));ok(!p.text.includes('candidature_admin'));ok(p.to[0].includes('qa-private-candidature'));
for(const patch of [{reference:'PART-0050&foo=evil'},{reference:''},{reference:'https://example.com'},{recette:false},{template_id:'unknown'},{prenom:'Other'},{activite:'other'},{id:'invalid'}]){assert.throws(()=>renderEvent({...e,...patch}),/UNVERIFIED_CANDIDATE/);count++;}
let calls=[],reqs=[];const db={rpc:async (name,args)=>{calls.push({name,args});return {data:name.includes('claim')?e:true}}};
const out=await processOne({db,eventId:id,apiKey:'mock-only',fetchFn:async (url,opts)=>{reqs.push({url,opts});return {ok:true,json:async()=>({id:provider})}}});
ok(out.ok&&out.state==='accepted');ok(calls.length===2);ok(calls[1].args.provider===provider);ok(calls[1].args.claim===claim);ok(reqs.length===1);ok(reqs[0].opts.headers['Idempotency-Key']==='helixcar-candidature-qa-v193/'+id);ok(JSON.parse(reqs[0].opts.body).text.includes('candidature_admin=PART-0050'));
console.log(count+' assertions passed, no external send');
