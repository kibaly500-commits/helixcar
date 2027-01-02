// Régression V83 : préparation, envoi et renvoi simulés. Aucun réseau ni compte réel.
import assert from 'node:assert/strict';import {creerDouble,etatDeBase,appeler,ID_DEVIS,pdfFictif} from './t_devis_securite.mjs';
let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++};const ok=a=>{assert.ok(a);n++};
for(const [prenom,nom,expected] of [['Camille','Martin','Bonjour Camille,'],['  Camille  ','Recette V58','Bonjour Camille,'],['Anne-Marie','Martin','Bonjour Anne-Marie,'],['Jean Pierre','Martin','Bonjour Jean Pierre,'],['','Martin','Bonjour,'],[null,'Martin','Bonjour,'],['<Camille>','Martin','Bonjour <Camille>,']]){
 const e=etatDeBase();Object.assign(e.tables.clients[0],{prenom,nom});
 const d=creerDouble(e);const p=await appeler(d,{action:'prepare',devis_id:ID_DEVIS,envoi_cle:'aa123456-1234-4234-8234-123456789abc',pdf_base64:pdfFictif()},{jwt:'jwt-admin'});
 if(p.statut!==200)console.log(p.json);eq(p.statut,200);const sent=await appeler(d,{action:'send_email',devis_id:ID_DEVIS,token:p.json.token,envoi_cle:'aa123456-1234-4234-8234-123456789abc'},{jwt:'jwt-admin'},{RESEND_API_KEY:'fake-local-only'});
 if(sent.statut!==200)console.log(sent.json);eq(sent.statut,200);eq(d.journal.resend.length,1);const mail=d.journal.resend[0];eq(mail.text.split('\n')[0],expected);ok(!mail.text.includes('Bonjour '+prenom+' '+nom));ok(mail.html.includes('<p>'+expected.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')+'</p>'));
 eq(mail.to,[e.tables.clients[0].email]);ok(mail.pieceOctets>1000);ok(mail.lien.includes('/devis.html?token='));eq(e.tables.devis[0].paiement_statut,'aucun');
 const again=await appeler(d,{action:'send_email',devis_id:ID_DEVIS,token:p.json.token,envoi_cle:'aa123456-1234-4234-8234-123456789abc'},{jwt:'jwt-admin'},{RESEND_API_KEY:'fake-local-only'});eq(again.statut,200);eq(d.journal.resend.length,1);
 const r=await appeler(d,{action:'prepare',devis_id:ID_DEVIS,envoi_cle:'bb123456-1234-4234-8234-123456789abc',pdf_base64:pdfFictif()},{jwt:'jwt-admin'});
 eq(r.statut,200);
 const resend=await appeler(d,{action:'send_email',devis_id:ID_DEVIS,token:r.json.token,envoi_cle:'bb123456-1234-4234-8234-123456789abc',renvoi:true},{jwt:'jwt-admin'},{RESEND_API_KEY:'fake-local-only'});
 eq(resend.statut,200);eq(d.journal.resend.length,2);
 eq(d.journal.resend[1].text.split('\n')[0],expected);ok(d.journal.resend[1].html.includes('<p>'+expected.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')+'</p>'));
 ok(d.journal.resend[1].text.includes('de nouveau'));eq(e.tables.devis.length,1);eq(e.tables.devis[0].paiement_statut,'aucun');
 }

console.log('=== '+n+' PASS / 0 FAIL ===');