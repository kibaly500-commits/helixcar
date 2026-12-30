import {renderMail} from './catalogue-v52.mjs';
function safeBase(base){const u=new URL(base);if(u.protocol!=='https:'||u.username||u.password)throw Error('INVALID_BASE');return u.hostname}
function money(n){if(n==null||!Number.isFinite(Number(n)))throw Error('MONTANT_MANQUANT');return Number(n).toFixed(2).replace('.',',')+' €'}
export function quoteMailFromFrozen({quote,client,secureLink,base,pdfBase64,pdfName,renvoi=false,validityLabel='Selon les conditions du devis',test=false}){
 if(!quote.reference||!quote.snapshot_devis||!pdfBase64||!pdfName)throw Error('DEVIS_NON_FIGE');
 const sn=quote.snapshot_devis, amount=money(sn.prix??quote.prix);
 const rendered=renderMail('quote',{prenom:[client.prenom,client.nom].filter(Boolean).join(' '),ref:quote.reference,details:{'Référence':quote.reference,'Montant TTC':amount,'Validité':validityLabel},actionUrl:secureLink,allowedHosts:[safeBase(base)],test});
 // Quote-specific content from existing server contract: actual attached PDF,
 // secure accept/refuse link, actual snapshot discount. Never recompute.
 const additions=[renvoi?'Voici de nouveau votre devis HelixCar.':null,sn.remise_parrainage_ttc!=null&&sn.prix_avant_remise_parrainage!=null?'Remise parrainage : '+money(sn.remise_parrainage_ttc)+' ; total TTC : '+amount+'.':null,'Le lien sécurisé vous permet de le consulter, de l’accepter ou de le refuser en ligne.'].filter(Boolean);
 const esc=v=>String(v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const newHtml=additions.map(p=>'<p style="font-size:15px;line-height:1.65;margin:0 0 14px">'+esc(p)+'</p>').join('');
 const anchor='<p style="margin:24px 0 22px">';
 if(!rendered.html.includes(anchor))throw Error('TEMPLATE_CHANGED');
 return {subject:rendered.subject,html:rendered.html.replace(anchor,newHtml+anchor),text:rendered.text.replace('Consulter mon devis :',additions.join('\n\n')+'\n\nConsulter mon devis :'),attachments:[{filename:pdfName,content:pdfBase64}]};
}
export function partnerApprovalMail({prenom,reference,secureLink,base,test=false}){
 if(!reference)throw Error('DOSSIER_NON_CONFIRME');
 return renderMail('partner_approved',{prenom,ref:reference,details:{'Référence':reference},actionUrl:secureLink,allowedHosts:[safeBase(base)],test});
}
export function storageAccessMail({reference,adresse,depotClient,recuperationClient,dateDepot,heureDepot,dateRecuperation,heureRecuperation,base,secureLink,paid,accepted,test=false}){
 if(!paid||!accepted||(!depotClient&&!recuperationClient)||!adresse)throw Error('STOCKAGE_NON_AUTORISE');
 const dates=[depotClient? 'Dépôt : '+(dateDepot||'date à confirmer')+' · '+(heureDepot||'heure à confirmer'):null,recuperationClient?'Récupération : '+(dateRecuperation||'date à confirmer')+' · '+(heureRecuperation||'heure à confirmer'):null].filter(Boolean).join(' / ');
 return renderMail('storage_access',{ref:reference,details:{'Référence':reference,'Date et heure':dates,'Point de remise':adresse},actionUrl:secureLink,allowedHosts:[safeBase(base)],test});
}

// Le fichier accepté/signé est figé par le moteur de signature ; aucun lien
// ni contrat ne peut être créé ici. Ne jamais rendre un mail « copie jointe »
// si le document exact n'est pas disponible.
export function contractCopyMail({kind,reference,version,secureLink,base,pdfBase64,pdfName,signatureVerified,approved,test=false}){
 if(!signatureVerified||!approved||!version||!reference||!pdfBase64||!pdfName)throw Error('CONTRAT_NON_VERIFIE');
 if(!['client','partenaire'].includes(kind))throw Error('DESTINATAIRE_INVALIDE');
 const templateId=kind==='client'?'client_contract_copy':'partner_contract_copy';
 return {...renderMail(templateId,{ref:reference,details:{'Référence':reference,'Version du contrat':version},actionUrl:secureLink,allowedHosts:[safeBase(base)],test}),attachments:[{filename:pdfName,content:pdfBase64}]};
}
