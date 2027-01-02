const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const QA=/^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$/i;
const DATE=/^\d{4}-\d{2}-\d{2}$/;
const TIME=/^([01]\d|2[0-3]):[0-5]\d$/;
export const HOST='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const FROM='HelixCar <devis@helixcar.fr>';
const EVENTS=['quote_available','payment_received'];
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fr=d=>d.split('-').reverse().join('/');
const rdv=(d,h)=>fr(d)+' à '+h;
const dt=v=>new Intl.DateTimeFormat('fr-FR',{dateStyle:'short',timeStyle:'short',timeZone:'Europe/Paris'}).format(new Date(v));
const money=v=>new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(v/100);
export function validateDocument(s){
 if(!s||s.recette!==true||!/^DEV-\d{4}-\d{4,8}-C\d{2,}$/.test(s.reference??'')||s.devis_initial!==s.reference.replace(/-C\d+$/,'')||!/^([a-f0-9]{32})$/.test(s.empreinte??'')
 ||![s.ancienne,s.nouvelle].every(v=>DATE.test(v??'')&&!isNaN(Date.parse(v)))||![s.heure_ancienne,s.heure_nouvelle].every(v=>TIME.test(v??''))||s.nouvelle+'T'+s.heure_nouvelle<=s.ancienne+'T'+s.heure_ancienne
 ||!Number.isSafeInteger(s.montant_centimes)||s.montant_centimes<0||s.montant_centimes>10000000||s.devise!=='EUR'||!Number.isFinite(Date.parse(s.valable_jusqua))||typeof s.conditions!=='string'||s.conditions.length>1200)
 throw Error('UNSAFE_CONTEXT');
}
export function validateSnapshot(s,event){
 validateDocument(s);if(s.evenement!==event||!EVENTS.includes(event)||!QA.test(s.email??''))throw Error('UNSAFE_CONTEXT');
 if(event==='payment_received'&&(s.provider!=='stripe_test'||s.montant_centimes<=0||!Number.isFinite(Date.parse(s.confirme_le))))throw Error('UNSAFE_PAYMENT');
}
export function renderMail(s,event){
 validateSnapshot(s,event); const quote=event==='quote_available';
 const prenom=String(s.prenom??'').trim().split(/\s+/)[0].slice(0,40);
 const greeting=prenom?'Bonjour '+prenom+',':'Bonjour,';
 const title=quote?'Votre devis complémentaire est disponible':'Votre supplément a bien été reçu';
 const intro=quote?'Merci pour votre confiance. Votre devis complémentaire de prolongation de stockage est prêt.': 'Merci ! Nous avons bien enregistré le règlement de votre supplément de stockage.';
 const next=quote?(s.montant_centimes===0?'Vous pouvez consulter et accepter votre devis depuis votre espace. Aucun supplément à régler.':'Nous vous invitons à consulter et accepter votre devis dans votre espace, puis à régler le supplément.'):'Notre équipe doit encore valider le créneau. Nous vous confirmerons votre nouveau rendez-vous par e-mail.';
 const unchanged='Votre réservation initiale reste inchangée tant que la prolongation n’est pas confirmée.';
 const qa=quote?'Spécimen de recette : utilisez uniquement le paiement de test, aucun débit réel.':'Scénario de recette Stripe : aucun débit réel. Ce message ne confirme pas la nouvelle date.';
 const rows=[['Référence',s.reference],['Devis initial',s.devis_initial],['Récupération initiale',rdv(s.ancienne,s.heure_ancienne)],['Récupération souhaitée',rdv(s.nouvelle,s.heure_nouvelle)],[quote?'Supplément TTC':'Supplément reçu (test)',money(s.montant_centimes)],[quote?'Devis valable jusqu’au':'Règlement enregistré le',dt(quote?s.valable_jusqua:s.confirme_le)+' (Paris)']];
 const url=HOST+'/index.html?connexion=1&'+(quote?'stockage_avenant='+encodeURIComponent(s.reference):'stockage_devis='+encodeURIComponent(s.devis_initial));
 const text=[greeting,intro,...rows.map(([k,v])=>k+' : '+v),next,unchanged,(quote?'Consulter mon devis complémentaire : ':'Voir mon rendez-vous de stockage : ')+url,'À bientôt, L’équipe HelixCar',qa].join('\n\n');
 let html='<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#14243b"><table role="presentation" width="100%" cellspacing="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="100%" cellspacing="0" style="max-width:560px;background:#fff;border:1px solid #dce4ee;border-radius:12px"><tr><td style="height:5px;background:#234b85">&nbsp;</td></tr><tr><td style="padding:24px 28px;border-bottom:1px solid #e6ecf2"><strong style="font-size:26px">HELI<span style="color:#a63f4b">X</span>CAR</strong><br><span style="font-size:10px;letter-spacing:2px">SERVICES AUTOMOBILES</span></td></tr><tr><td style="padding:28px"><p style="font-size:11px;color:#315b95;letter-spacing:1.6px;font-weight:bold">STOCKAGE</p><h1 style="font-size:24px">'+esc(title)+'</h1><p>'+esc(greeting)+'</p><p>'+esc(intro)+'</p><table role="presentation" width="100%" cellpadding="9" cellspacing="0" style="background:#eff4fa;border-radius:8px">';
 for(const [k,v] of rows)html+='<tr><td style="border-bottom:1px solid #dce4ee">'+esc(k)+'</td><td style="text-align:right;font-weight:bold;border-bottom:1px solid #dce4ee">'+esc(v)+'</td></tr>';
 html+='</table><p>'+esc(next)+'</p><p>'+esc(unchanged)+'</p><p style="text-align:center;margin:25px 0"><a style="display:inline-block;background:#234b85;color:#fff;text-decoration:none;padding:14px 22px;border-radius:6px" href="'+esc(url)+'">'+(quote?'Consulter mon devis complémentaire':'Voir mon rendez-vous de stockage')+'</a></p><p>À bientôt,<br>L’équipe HelixCar</p><p style="font-size:12px;color:#526174">'+esc(qa)+'</p></td></tr></table></td></tr></table></body></html>';
 return {from:FROM,to:[s.email],subject:'[TEST HELIXCAR] '+title+' — '+s.reference,html,text};
}
const rpc=async(db,name,args)=>{const r=await db.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;};
export async function processAvenantMail({db,id,event,actor,apiKey,fetchFn=fetch,createPdf}){
 if(!UUID.test(id??'')||!UUID.test(actor??'')||!EVENTS.includes(event)||!apiKey)return {ok:false,state:'invalid'};
 const c=await rpc(db,'hc_stockage_avenant_mail_claim_v216',{p_id:id,p_event:event,p_actor:actor});
 if(c?.code!=='CLAIMED'||!UUID.test(c.token??''))return {ok:c?.code==='ACCEPTED',state:c?.code||'not_claimed'};
 const finish=async(state,provider=null)=>rpc(db,'hc_stockage_avenant_mail_finish_v216',{p_id:id,p_event:event,p_token:c.token,p_etat:state,p_provider:provider});
 let mail;try{mail=renderMail(c.snapshot,event);if(event==='quote_available'&&createPdf){mail.attachments=[{filename:c.snapshot.reference+'-SPECIMEN.pdf',content:await createPdf(c.snapshot)}];}}catch{await finish('failed');return {ok:false,state:'failed'};}
 try{const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-stockage-avenant-v216/'+id+'/'+event},body:JSON.stringify(mail)});
 if(!res.ok){const st=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(st);return {ok:false,state:st};}
 const parsed=await res.json();if(!UUID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
 if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
 return {ok:true,state:'accepted'};}catch{try{await finish('ambiguous');}catch{}return {ok:false,state:'ambiguous'};}
}
