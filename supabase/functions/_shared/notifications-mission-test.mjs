import {PREVIEW} from './stripe-payment.mjs';
const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export function messageAttribution(n,from){
 const s=n.snapshot,m=s.mission,role=n.role_destinataire;
 const event=n.evenement||'attribution';
 const labels={depart:'Mission lancée',arrivee:'Véhicule livré',restitution_depart:'Restitution lancée',restitution_arrivee:'Restitution effectuée',terminee:'Mission terminée et contrôlée',validee:'Mission validée par HelixCar'};
 const title=labels[event]||'Prise en charge confirmée';
 const introduction=event!=='attribution' ? title+'. Consultez votre espace pour le suivi.' : role==='client'?'Votre convoyage est pris en charge par '+s.convoyeur_nom+'.':role==='convoyeur'?'Votre acceptation est confirmée. Voici les consignes propres à votre mission.':'Mission attribuée à '+s.convoyeur_nom+'.';
 let html='<h1>'+esc(title)+' — TEST</h1><p>'+esc(introduction)+'</p><p>Référence : '+esc(m.reference)+'</p><p>'+esc(m.ville_depart)+' → '+esc(m.ville_arrivee)+'</p>';
 if(role==='convoyeur'&&event==='attribution'){
   html+='<p>Rémunération prévue : '+esc(Number(m.remuneration_prevue).toFixed(2))+' €</p>';
   for(const [label,value] of [['Véhicule',[m.marque_modele,m.immatriculation].filter(Boolean).join(' — ')],['Prise en charge',m.date_prise_en_charge],['Adresse de départ',m.adresse_depart],['Contact de départ',[m.contact_depart_nom,m.contact_depart_tel].filter(Boolean).join(' — ')],['Livraison',m.date_livraison],['Adresse de livraison',m.adresse_arrivee],['Contact de livraison',[m.contact_arrivee_nom,m.contact_arrivee_tel].filter(Boolean).join(' — ')],['Consignes',m.consignes]]){
     if(value)html+='<p><strong>'+label+'</strong><br>'+esc(value)+'</p>';
   }
   if(m.restitution)html+='<p><strong>Restitution prévue</strong><br>'+esc(m.adresse_restitution)+'<br>'+esc(m.date_restitution_depart)+'</p>';
   if(s.point_remise){
     html+='<p><strong>Point de remise HelixCar</strong><br>'+esc(s.point_remise.adresse)+'</p>';
     if(s.point_remise.arriveeAvantStockage)html+='<p>Avant stockage : remettre le véhicule au point de remise après sa prise en charge chez le client.</p>';
     if(s.point_remise.departApresStockage)html+='<p>Après stockage : récupérer le véhicule au point de remise, puis le livrer à la destination prévue.</p>';
   }
 }
 html+='<p>Scénario de recette fictif. Ne réalisez aucun déplacement.</p><p><a href="'+PREVIEW+'/dashboard.html">Ouvrir mon espace HelixCar</a></p>';
 return {from,to:[n.destinataire],subject:'[TEST] '+title+' — '+m.reference,html};
}
export async function envoyerNotificationsMissionTest(missionId,{sb,env,fetchFn=fetch,now=()=>Date.now()}){
 if(!env.RESEND_API_KEY||!env.RESEND_FROM)throw new Error('EMAIL_CONFIGURATION');
 const check=async p=>{const r=await p;if(r.error)throw new Error('PERSISTENCE');return r.data;};
 if(await check(sb.rpc('hc_mission_notifications_test_autorisee',{p_mission_id:missionId}))!==true)throw new Error('MISSION_HORS_RECETTE');
 const rows=await check(sb.from('notifications_mission_test').select('*').eq('mission_id',missionId));
 for(let n of rows){
   if(n.fournisseur_id)continue;
   if(!['helixcarpro@gmail.com','helixcarpro+qa-final01@gmail.com','kibaly500@gmail.com','kibaly500+qa-final01@gmail.com'].includes(n.destinataire.toLowerCase()))throw new Error('DESTINATAIRE_HORS_RECETTE');
   if(!n.premier_essai){
     if(n.role_destinataire==='convoyeur'&&(n.evenement||'attribution')==='attribution'){
       const remise=await check(sb.rpc('point_remise_mission',{p_mission_id:missionId}));
       n={...n,snapshot:{...n.snapshot,point_remise:remise}};
     }
     await check(sb.from('notifications_mission_test').update({payload:messageAttribution(n,env.RESEND_FROM),premier_essai:new Date(now()).toISOString()}).eq('id',n.id).is('premier_essai',null));
   }
   n=await check(sb.from('notifications_mission_test').select('*').eq('id',n.id).single());
   if(n.fournisseur_id)continue;
   if(now()-Date.parse(n.premier_essai)>=23*3600000)throw new Error('EMAIL_RECONCILIATION_REQUIRED');
   const r=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+env.RESEND_API_KEY,'Content-Type':'application/json','Idempotency-Key':'helixcar-mission-test/'+n.id},body:JSON.stringify(n.payload)});
   const d=await r.json();if(!r.ok||!d.id)throw new Error('EMAIL_RETRY_REQUIRED');
   await check(sb.from('notifications_mission_test').update({fournisseur_id:d.id}).eq('id',n.id));
 }
 return {ok:true};
}


// V74 strict diagnostic: inspect the exact current event, never replay historical jobs here.
const ROLES = Object.freeze({attribution:['client','convoyeur','admin'],depart:['client','admin'],arrivee:['client','admin'],restitution_depart:['client','admin'],restitution_arrivee:['client','admin'],terminee:['client','admin'],validee:['client','admin']});
export function evenementCourant(m){
 if(!m || m.type_mission!=='convoyage')return null;
 if(m.statut==='terminee'&&m.validee_paiement===true)return 'validee';
 if(m.statut==='edl_termine')return m.restitution===true?'restitution_arrivee':'arrivee';
 return ({acceptee:'attribution',en_cours:'depart',restitution_requise:'arrivee',restitution_en_cours:'restitution_depart',terminee:'terminee'})[m.statut]??null;
}
export function verifierNotificationsMission(m,rows,expectedEvent=null){
 const event=evenementCourant(m);
 if(!event || (expectedEvent!==null&&expectedEvent!==event))return {ok:false,etat:'hors_evenement',evenement:event,attendus:0,acceptes:0};
 const roles=ROLES[event];
 const selected=rows.filter(n=>n.mission_id===m.id&&n.evenement===event);
 const counts=Object.fromEntries(roles.map(role=>[role,selected.filter(n=>n.role_destinataire===role)]));
 const missing=roles.filter(role=>counts[role].length===0);
 const ambiguous=roles.some(role=>counts[role].length>1)||selected.some(n=>!roles.includes(n.role_destinataire));
 const accepted=roles.filter(role=>counts[role].length===1&&typeof counts[role][0].fournisseur_id==='string'&&counts[role][0].fournisseur_id.trim()!=='').length;
 const repeatedProvider=new Set(selected.filter(row=>row.fournisseur_id).map(row=>row.fournisseur_id)).size!==selected.filter(row=>row.fournisseur_id).length;
 const etat=ambiguous||repeatedProvider?'a_rapprocher':missing.length?'preuve_manquante':accepted===roles.length?'accepte_prestataire':'a_verifier';
 return {ok:etat==='accepte_prestataire',etat,evenement:event,attendus:roles.length,acceptes:accepted,roles_manquants:missing};
}
export async function verifierNotificationsMissionTest(missionId,{sb,expectedEvent=null}){
 const check=async p=>{const r=await p;if(r.error)throw new Error('PERSISTENCE');return r.data;};
 if(await check(sb.rpc('hc_mission_notifications_test_autorisee',{p_mission_id:missionId}))!==true)throw new Error('MISSION_HORS_RECETTE');
 const mission=await check(sb.from('missions').select('id,type_mission,statut,restitution,validee_paiement').eq('id',missionId).single());
 const current=evenementCourant(mission);
 if(!current)return verifierNotificationsMission(mission,[],expectedEvent);
 // Never read personal payload, destination or snapshot for diagnosis. Existing accepted rows
 // are reconciled as accepted, never delivered or sent again. Pending rows require fresh source
 // proof and dedicated QA transport; this endpoint cannot implicitly dispatch them.
 const rows=await check(sb.from('notifications_mission_test').select('mission_id,evenement,role_destinataire,fournisseur_id').eq('mission_id',missionId).eq('evenement',current));
 return verifierNotificationsMission(mission,rows,expectedEvent);
}

// Strict fresh EDL path. Nothing historical is sent; old/admin calls lacking explicit phase
// only reconcile. Existing legacy export above stays untouched for independently audited callers.
export async function envoyerNotificationsMissionTestCourantes(missionId,{sb,env,expectedEvent,fetchFn=fetch,now=()=>Date.now()}){
 const initial=await verifierNotificationsMissionTest(missionId,{sb,expectedEvent});
 if(initial.ok||initial.etat!=='a_verifier'||!['depart','arrivee','restitution_depart','restitution_arrivee'].includes(expectedEvent))return initial;
 const check=async p=>{const r=await p;if(r.error)throw new Error('PERSISTENCE');return r.data;};
 // Missing or stale V71 source authorization is a hard stop, not an exception-triggered send.
 const proof=await sb.rpc('hc_mission_mail_edl_source_v74',{p_mission:missionId,p_event:expectedEvent});
 if(proof.error||proof.data!==true)return {...initial,ok:false,etat:'preuve_manquante'};
 if(!env.RESEND_API_KEY||!env.RESEND_FROM)return {...initial,ok:false,etat:'a_verifier'};
 // Only the current event, never all rows from a mission.
 let rows=await check(sb.from('notifications_mission_test').select('*').eq('mission_id',missionId).eq('evenement',expectedEvent));
 const m=await check(sb.from('missions').select('id,type_mission,statut,restitution,validee_paiement').eq('id',missionId).single());
 const current=verifierNotificationsMission(m,rows,expectedEvent);
 if(current.ok||current.etat!=='a_verifier')return current;
 const pending=rows.filter(n=>!n.fournisseur_id);
 if(pending.some(n=>!Number.isFinite(Date.parse(n.cree_le))||now()-Date.parse(n.cree_le)<0||now()-Date.parse(n.cree_le)>=15*60000||n.premier_essai&&(!Number.isFinite(Date.parse(n.premier_essai))||now()-Date.parse(n.premier_essai)>=15*60000)))return {...current,ok:false,etat:'a_rapprocher'};
 const allowed=['helixcarpro@gmail.com','helixcarpro+qa-final01@gmail.com','kibaly500@gmail.com','kibaly500+qa-final01@gmail.com'];
 if(pending.some(n=>!allowed.includes(String(n.destinataire||'').toLowerCase())))return {...current,ok:false,etat:'a_rapprocher'};
 for(let n of pending){
   // A concurrent transition or scope removal aborts the remaining attempt.
   const before=await verifierNotificationsMissionTest(missionId,{sb,expectedEvent});
   if(before.ok)return before;if(before.etat!=='a_verifier')return before;
   const still=await sb.rpc('hc_mission_mail_edl_source_v74',{p_mission:missionId,p_event:expectedEvent});if(still.error||still.data!==true)return {...before,ok:false,etat:'preuve_manquante'};
   if(!n.premier_essai)await check(sb.from('notifications_mission_test').update({payload:messageAttribution(n,env.RESEND_FROM),premier_essai:new Date(now()).toISOString()}).eq('id',n.id).is('premier_essai',null));
   n=await check(sb.from('notifications_mission_test').select('*').eq('id',n.id).single());
   if(n.fournisseur_id)continue;
   if(n.mission_id!==missionId||n.evenement!==expectedEvent||!allowed.includes(String(n.destinataire||'').toLowerCase())||!Array.isArray(n.payload?.to)||n.payload.to.length!==1||n.payload.to[0]!==n.destinataire||n.payload.from!==env.RESEND_FROM||!String(n.payload.subject||'').startsWith('[TEST] ')||n.payload.cc||n.payload.bcc||n.payload.attachments)return {...current,ok:false,etat:'a_rapprocher'};
   const r=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+env.RESEND_API_KEY,'Content-Type':'application/json','Idempotency-Key':'helixcar-mission-test/'+n.id},body:JSON.stringify(n.payload)});
   const d=await r.json();if(!r.ok||!d.id)return {...current,ok:false,etat:'a_verifier'};
   await check(sb.from('notifications_mission_test').update({fournisseur_id:d.id}).eq('id',n.id));
 }
 return await verifierNotificationsMissionTest(missionId,{sb,expectedEvent});
}
