import {templates,renderMail} from '../catalogue.mjs';
import fs from 'node:fs';
import assert from 'node:assert/strict';
const pairs=[['confirmation','auth_activation'],['recovery','auth_reset'],['email_change','auth_change_email']];
for(const [name,id] of pairs){
 const r=renderMail(id,{details:{},actionUrl:'https://example.invalid/auth-placeholder',allowedHosts:['example.invalid']});
 let html=r.html.replace('https://example.invalid/auth-placeholder','{{ .ConfirmationURL }}');
 html=html.replace('>Bonjour,</p>','>Bonjour{{ if .Data.prenom }} {{ .Data.prenom }}{{ else if .Data.first_name }} {{ .Data.first_name }}{{ else if .Data.given_name }} {{ .Data.given_name }}{{ end }},</p>');assert(html.includes('{{ if .Data.prenom }}'));
 if(name==='email_change'){html=html.replace('Une modification de votre adresse e-mail a été demandée.','Une modification de votre adresse e-mail a été demandée vers <strong>{{ .NewEmail }}</strong>.');assert(html.includes('{{ .NewEmail }}'));}
 assert.equal((html.match(/\{\{ \.ConfirmationURL \}\}/g)||[]).length,1);assert(!html.includes('example.invalid'));
 fs.writeFileSync(new URL(name+'.html',import.meta.url),html);
 fs.writeFileSync(new URL(name+'.subject.txt',import.meta.url),r.subject);
}
console.log('PASS 3 modèles Auth : lien natif préservé, aucune URL ou jeton figé.');
