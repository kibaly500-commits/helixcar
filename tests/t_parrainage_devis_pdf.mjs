import fs from 'node:fs';import os from 'node:os';import path from 'node:path';import vm from 'node:vm';import assert from 'node:assert/strict';import {execFileSync} from 'node:child_process';import * as acorn from 'acorn';import {jsPDF} from 'jspdf';import {construirePdfServeur} from '../supabase/functions/_shared/devis-pdf.mjs';
const src=fs.readFileSync('tests/t_devis_commun.js','utf8');const ast=acorn.parse(src,{ecmaVersion:'latest'});const d=ast.body.find(n=>n.type==='VariableDeclaration'&&n.declarations[0].id.name==='DEMANDES').declarations[0].init;
const demandes=vm.runInNewContext('('+src.slice(d.start,d.end)+')');const c={...demandes.nettoyage,prenom:'Client',nom:'Fictif',email:'qa@example.invalid'};
const dossier={reference:'QA-PARRAINAGE',prix:111.59,prix_avant_remise_parrainage:123.99,remise_parrainage_ttc:12.40,statut:'genere',date_generation:'2026-12-25T10:00:00Z'};
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'hc-parrainage-pdf-'));try{
 const doc=construirePdfServeur(jsPDF,c,dossier),f=path.join(dir,'nettoyage.pdf');fs.writeFileSync(f,Buffer.from(doc.output('arraybuffer')));
 const txt=execFileSync('pdftotext',['-layout',f,'-'],{encoding:'utf8'});assert.match(txt,/Tarif avant remise/);assert.match(txt,/123,99/);assert.match(txt,/Remise parrainage 10 %/);assert.match(txt,/12,40/);assert.match(txt,/111,59/);console.log('PASS - PDF nettoyage réel : brut 123,99 €, remise 12,40 €, net 111,59 €');
 const normal=construirePdfServeur(jsPDF,c,{...dossier,prix:123.99,prix_avant_remise_parrainage:null,remise_parrainage_ttc:null});const f2=path.join(dir,'normal.pdf');fs.writeFileSync(f2,Buffer.from(normal.output('arraybuffer')));const t2=execFileSync('pdftotext',['-layout',f2,'-'],{encoding:'utf8'});assert.doesNotMatch(t2,/Remise parrainage/);assert.match(t2,/123,99/);console.log('PASS - PDF sans remise : mise en page normale et prix inchangés');
 assert.ok(fs.readFileSync('devis.html','utf8').includes('Remise parrainage 10 %'));assert.ok(fs.readFileSync('supabase/functions/devis-secure/index.ts','utf8').includes('infoRemise'));console.log('PASS - récapitulatif mobile et e-mail reprennent la remise figée');
}finally{fs.rmSync(dir,{recursive:true,force:true});}
const {creerDouble,etatDeBase,appeler,pdfFictif,ID_DEVIS}=await import('./t_devis_securite.mjs');
const e=etatDeBase();
Object.assign(e.tables.devis[0],{prix:111.59,prix_avant_remise_parrainage:123.99,remise_parrainage_ttc:12.40,parrainage_avantage_id:'av-1'});
e.tables.parrainage_avantages=[{id:'av-1',etat:'reserve',consomme_devis_id:ID_DEVIS}];
const double=creerDouble(e),cle='cle-qa-parrainage';
const prep=await appeler(double,{action:'prepare',devis_id:ID_DEVIS,pdf_base64:pdfFictif(),pdf_mime:'application/pdf',envoi_cle:cle},{jwt:'jwt-admin'});
assert.equal(prep.statut,200,JSON.stringify(prep.json));assert.equal(e.tables.devis[0].snapshot_devis.remise_parrainage_ttc,12.40);
const envoi=await appeler(double,{action:'send_email',devis_id:ID_DEVIS,token:prep.json.token,envoi_cle:cle},{jwt:'jwt-admin'},{RESEND_API_KEY:'fake'});
assert.equal(envoi.statut,200,JSON.stringify(envoi.json));assert.equal(double.journal.resend.length,1);
for(const s of [double.journal.resend[0].html,double.journal.resend[0].text]){assert.match(s,/12,40/);assert.match(s,/111,59/);}
const lire=()=>appeler(double,{action:'get',token:prep.json.token});
let publicDevis=await lire();assert.equal(publicDevis.statut,200,JSON.stringify(publicDevis.json));assert.equal(publicDevis.json.devis.remise_a_controler,false);
e.tables.parrainage_avantages[0].etat='a_controler';publicDevis=await lire();assert.equal(publicDevis.json.devis.remise_a_controler,true);
console.log('PASS - e-mail simulé et consultation client : montants figés et remise invalidée signalée');
