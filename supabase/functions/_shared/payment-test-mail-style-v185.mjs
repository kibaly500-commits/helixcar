import {renderMail} from '../helixcar-mails-v56/catalogue.mjs';
import {PREVIEW} from './stripe-payment.mjs';
const QA='helixcarpro+qa-final01@gmail.com';
const ADMIN='helixcarpro@gmail.com';
const endGreeting='<p style="font-size:15px;line-height:1.6;margin:20px 0 0">À bientôt,';
const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const base64=bytes=>{let s='';for(const b of bytes)s+=String.fromCharCode(b);return btoa(s);};
function messageEnPlus(rendered,messages){
 if(rendered.html.split(endGreeting).length!==2)throw Error('UNEXPECTED_PAYMENT_MAIL_LAYOUT');
 let extra=messages.map(p=>'<p style="font-size:15px;line-height:1.65;margin:0 0 14px">'+esc(p)+'</p>').join('');
 return {...rendered,html:rendered.html.replace(endGreeting,extra+endGreeting)};
}
// The historical Stripe sandbox already permits this single owned QA email; do not broaden it.
export function renderPaymentTestEmails(f,{pending,bytes,from}){
 if(!f||f.snapshot?.email!==QA||!/^DEV-\d{4}-\d{4,8}$/.test(f.snapshot.reference??'')||!Number.isSafeInteger(f.montant_centimes)||f.montant_centimes<=0||!Number.isSafeInteger(pending)||pending<0||pending>1000||!(bytes instanceof Uint8Array)||!bytes.length||typeof from!=='string'||!from)throw Error('INVALID_QA_PAYMENT_MAIL_CONTEXT');
 const host=new URL(PREVIEW).hostname;
 const ref=f.snapshot.reference,amount=new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(f.montant_centimes/100);
 const vars={prenom:'',ref,details:{'Référence':ref,'Montant TTC':amount},actionUrl:PREVIEW+'/dashboard.html',allowedHosts:[host],test:true,preview:true};
 const client=messageEnPlus(renderMail('payment_client',vars),[pending?'Il reste quelques informations à compléter dans votre espace afin de préparer votre convoyage.':'Votre dossier sera vérifié avant publication de la mission.','Aucun débit réel. Le document joint est sans valeur fiscale et ne constitue pas une facture.']);
 const admin=messageEnPlus(renderMail('payment_admin',vars),['Paiement Stripe de test : aucun débit réel. '+pending+' information(s) restent à compléter. Le dossier demeure soumis à la validation HelixCar.']);
 return {clientPayload:{from,to:[QA],subject:'[TEST] Votre paiement a bien été accepté — '+ref,html:client.html,attachments:[{filename:f.numero+'.pdf',content:base64(bytes)}]},
 adminPayload:{from,to:[ADMIN],subject:'[TEST] Paiement confirmé — '+ref,html:admin.html}};
}
