const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const QA=/^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$/i;
const DATE=/^\d{4}-\d{2}-\d{2}$/;
const TIME=/^([01]\d|2[0-3]):[0-5]\d$/;
const FROM='HelixCar <devis@helixcar.fr>';
const HOST='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fr=d=>d.split('-').reverse().join('/');
const rdv=(d,h)=>fr(d)+' à '+h;
export function renderConfirmation(s){
 if(!s||s.recette!==true||!QA.test(s.email)||!/^DEV-\d{4}-\d{4,8}$/.test(s.reference??'')||![s.depot,s.ancienne,s.nouvelle].every(v=>DATE.test(v??''))||![s.heure_depot,s.heure_ancienne,s.heure_nouvelle].every(v=>TIME.test(v??''))||s.nouvelle+'T'+s.heure_nouvelle>=s.ancienne+'T'+s.heure_ancienne)throw Error('UNSAFE_CONTEXT');
 if(!s.vehicule||!UUID.test(s.vehicule.id??'')||typeof s.vehicule.modele!=='string'||s.vehicule.modele.length>100||typeof s.vehicule.immatriculation!=='string'||!s.vehicule.immatriculation.trim()||s.vehicule.immatriculation.length>30)throw Error('UNSAFE_VEHICLE');
 const prenom=String(s.prenom??'').trim().split(/\s+/)[0].slice(0,40);
 const decision=s.decision??'confirmee';if(!['confirmee','refusee'].includes(decision))throw Error('UNSAFE_DECISION');
 const refused=decision==='refusee';if(refused&&(typeof s.motif!=='string'||s.motif.trim().length<3||s.motif.length>300))throw Error('UNSAFE_REASON');
 const vehicleLabel=[s.vehicule.modele,s.vehicule.immatriculation].map(v=>v.replace(/[\r\n\t]+/g,' ').trim()).filter(Boolean).join(' · ');
 const title=refused?'Restitution anticipée refusée pour un véhicule':'Restitution anticipée confirmée pour un véhicule';
 const subject='[TEST HELIXCAR] '+title+' — '+s.reference;
 const intro='Véhicule concerné : '+vehicleLabel+'. '+(refused?'Votre demande de restitution anticipée pour ce véhicule est refusée. Son créneau de récupération reste inchangé.':'Votre demande de restitution anticipée pour ce véhicule est confirmée. Voici ses rendez-vous actualisés.');
 const rows=[['Véhicule',vehicleLabel],['Dépôt inchangé',rdv(s.depot,s.heure_depot)],[refused?'Récupération maintenue':'Ancienne récupération',rdv(s.ancienne,s.heure_ancienne)],[refused?'Date souhaitée (non confirmée)':'Nouvelle récupération',rdv(s.nouvelle,s.heure_nouvelle)]];
 if(refused)rows.push(['Motif',s.motif]);
 const url='https://'+HOST+'/index.html?connexion=1&stockage_devis='+encodeURIComponent(s.reference)+'&stockage_vehicule='+encodeURIComponent(s.vehicule.id);
 const lines=[prenom?'Bonjour '+prenom+',':'Bonjour,',intro,...rows.map(([k,v])=>k+' : '+v+'.'),'Les autres véhicules conservent leurs rendez-vous. Aucun débit ni remboursement automatique.','Voir mon rendez-vous de stockage : '+url,'À bientôt, L’équipe HelixCar','Scénario de recette : aucun déplacement ni paiement à effectuer.'];
 let html='<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#14243b"><table role="presentation" width="100%" cellspacing="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="100%" cellspacing="0" style="max-width:560px;background:#fff;border:1px solid #dce4ee;border-radius:12px"><tr><td style="height:5px;background:#234b85">&nbsp;</td></tr><tr><td style="padding:24px 28px;border-bottom:1px solid #e6ecf2"><strong style="font-size:26px">HELI<span style="color:#a63f4b">X</span>CAR</strong><br><span style="font-size:10px;letter-spacing:2px">SERVICES AUTOMOBILES</span></td></tr><tr><td style="padding:28px"><p style="font-size:11px;color:#315b95;letter-spacing:1.6px;font-weight:bold">STOCKAGE</p><h1 style="font-size:24px">'+esc(title)+'</h1><p>'+esc(lines[0])+'</p><p>'+esc(lines[1])+'</p><table role="presentation" width="100%" cellpadding="9" cellspacing="0" style="background:#eff4fa;border-radius:8px">';
 for(let [k,v] of rows)html+='<tr><td style="border-bottom:1px solid #dce4ee">'+esc(k)+'</td><td style="text-align:right;font-weight:bold;border-bottom:1px solid #dce4ee">'+esc(v)+'</td></tr>';
 html+='</table><p>Les autres véhicules conservent leurs rendez-vous. Aucun débit ni remboursement automatique.</p><p style="text-align:center;margin:25px 0"><a style="display:inline-block;background:#234b85;color:#fff;text-decoration:none;padding:14px 22px;border-radius:6px" href="'+esc(url)+'">Voir mon rendez-vous de stockage</a></p><p>À bientôt,<br>L’équipe HelixCar</p><p style="font-size:12px;color:#526174">Scénario de recette : aucun déplacement ni paiement à effectuer.</p></td></tr></table></td></tr></table></body></html>';
 return {from:FROM,to:[s.email],subject,html,text:lines.join('\n\n')};
}
const rpc=async(db,name,args)=>{let r=await db.rpc(name,args);if(r.error)throw Error('PERSISTENCE');return r.data;};
export async function processConfirmation({db,id,admin,apiKey,fetchFn=fetch}){
 if(!UUID.test(id??'')||!UUID.test(admin??'')||!apiKey)return {ok:false,state:'invalid'};
 const c=await rpc(db,'hc_stockage_lot_retrait_mail_claim_v226',{p_id:id,p_actor:admin});
 if(c?.code!=='CLAIMED'||!UUID.test(c.token??''))return {ok:c?.code==='ACCEPTED',state:c?.code||'not_claimed'};
 const finish=async(state,provider=null)=>rpc(db,'hc_stockage_lot_retrait_mail_finish_v226',{p_id:id,p_token:c.token,p_etat:state,p_provider:provider});
 let mail;try{mail=renderConfirmation(c.snapshot);}catch{await finish('failed');return {ok:false,state:'failed'};}
 try{const res=await fetchFn('https://api.resend.com/emails',{method:'POST',headers:{Authorization:'Bearer '+apiKey,'Content-Type':'application/json','Idempotency-Key':'helixcar-stockage-lot-retrait-v226/'+id},body:JSON.stringify(mail)});
 if(!res.ok){const st=res.status>=400&&res.status<500&&res.status!==408&&res.status!==429?'failed':'ambiguous';await finish(st);return {ok:false,state:st};}
 const parsed=await res.json();if(!UUID.test(parsed?.id??'')){await finish('ambiguous');return {ok:false,state:'ambiguous'};}
 if(await finish('accepted',parsed.id)!==true)return {ok:false,state:'ambiguous'};
 return {ok:true,state:'accepted'};}catch{try{await finish('ambiguous');}catch{}return {ok:false,state:'ambiguous'};}
}
