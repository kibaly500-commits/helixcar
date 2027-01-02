// Isolated integration only. No network sender. Never enable against shared Supabase.
// db is a local disposable PGlite connection; caller is a trusted committed-event adapter.
import {planMail} from './route.mjs';
export const TEST_CONFIG=Object.freeze({
 mode:'recipe',allowedRecipients:Object.freeze(['qa@example.invalid','qa2@example.invalid']),
 allowedHosts:Object.freeze(['example.invalid']),sender:'HelixCar Test <test@example.invalid>',
 enabledTemplates:Object.freeze([]),exclusiveTemplates:Object.freeze([])
});
export async function registerCommittedEvent(tx,template,event,{exclusive=false,queue=true}={}){
 const config={...TEST_CONFIG,exclusiveTemplates:exclusive?[template]:[]};
 const m=planMail(template,event,config);
 const result=await tx.query('select private.hc_mail_expect($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9,$10) id',[
   m.eventKey,m.templateId,m.reference,m.entityId,m.recipientRole,m.recipient,m.route,
   m.payload===null?null:JSON.stringify(m.payload),m.exclusiveTransport,m.validUntil
 ]);
 let job=null;
 // Unretired legacy channels and sensitive specialized transports are tracked,
 // but cannot be sent by the generic queue.
 if(queue&&m.exclusiveTransport&&m.route==='resend'){
   const r=await tx.query('select private.hc_enqueue_email($1,$2,$3,$4,$5::jsonb) id',
   [m.eventKey,m.templateId,m.entityId,m.recipient,JSON.stringify(m.payload)]);
   job=r.rows[0].id;
 }
 return {id:result.rows[0].id,job,route:m.route,key:m.eventKey};
}

// The first real workflow adapter: source rows are emitted by the secured creation
// RPC in request-adapter.sql, not by the browser. The db is isolated only.
// Retry always uses the same committed event ID. The recipient cannot be edited.
export async function connectRequestFromCommittedRows(db,entityId){
 return db.transaction(async tx=>{
  const r=await tx.query("select * from private.hc_email_business_intents_v51 where entity_id=$1 and mode='recette' order by recipient_role",[entityId]);
  if(!r.rows.length)return [];
  if(r.rows.length!==2||new Set(r.rows.map(x=>x.recipient_role)).size!==2)throw new Error('MAIL_INTENTION_INCOMPLETE');
  const results=[];
  for(const row of r.rows){
   const event={entityId:row.entity_id,eventId:row.id,reference:row.reference,recipientRole:row.recipient_role,recipient:row.recipient,proof:{requestCommitted:true},variables:{...row.variables,actionUrl:'https://example.invalid/fixture'}};
   results.push(await registerCommittedEvent(tx,row.template_id,event,{exclusive:true}));
  }
  return results;
 });
}

// V57: joins a completed fictive decision to its frozen accounting line and
// partner identity inside the local fixture. No attachment paths, private
// explanations, or real contractual evidence are exposed in e-mail.
export async function connectRefusalFromV57(db,dossierId){
 return db.transaction(async tx=>{
  const q=await tx.query(`select d.id,d.mission_id,d.mission_reference,d.etat,d.taux,d.brut_centimes,d.motif_decision,d.decide_le,
    l.montant_centimes,l.financier_reel,p.prenom,p.email
   from private.hc_annulation_staging_dossiers d
   join private.hc_annulation_staging_lignes l on l.dossier_id=d.id
   join public.convoyeurs p on p.id=d.partenaire_id and p.auth_user_id=d.compte_partenaire
   join private.hc_annulation_staging_messages m on m.dossier_id=d.id and m.evenement='decision'
   join private.hc_annulation_staging_config f on f.id and f.simulation
   join private.hc_mail_fixture_contract_approval c on c.dossier_id=d.id and c.approved_fictive
   where d.id=$1 and d.initiateur='convoyeur' and d.etat='penalite_decidee_fictive' and d.taux=100
   and d.decide_le is not null and d.preuve_ref is not null and l.sens='vers_helixcar'
   and l.financier_reel=false and l.montant_centimes=d.brut_centimes`,[dossierId]);
  if(q.rows.length!==1)return null;
  const d=q.rows[0],fmt=n=>new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(Number(n)/100);
  return registerCommittedEvent(tx,'convoyage_proof_rejected',{
   entityId:d.mission_id,eventId:d.id,reference:d.mission_reference,
   recipientRole:'partenaire',recipient:d.email,
   proof:{proofRejected:true,decisionCommitted:true,contractPenaltyApproved:true,penaltyDecisionRecorded:true,contestAvailable:true},
   variables:{prenom:d.prenom,refusalReasonCode:d.motif_decision,details:{'Référence':d.mission_reference,'Rémunération prévue':fmt(d.brut_centimes),'Pénalité appliquée':fmt(d.montant_centimes)},actionUrl:'https://example.invalid/fixture'}
  },{exclusive:true});
 });
}

// Resolve only the source events whose exact gates are represented by the real
// schema. Specialized quote transport and missions with unverified documents
// stay candidates. This is a local PGlite harness, not a send endpoint.
export async function connectVerifiedDevisSource(db,sourceEventId){
 return db.transaction(async tx=>{
  const r=await tx.query(`select e.id,e.template_id,e.recipient_role,e.source_version,d.id as devis_id,d.reference,d.version_envoyee,d.version_acceptee,d.date_acceptation,d.expire_le,d.paiement_statut,d.paiement_confirme_le,d.prix,c.prenom,c.email
    from private.hc_mail_source_events_v56 e join public.devis d on e.source_id=d.id and e.client_id=d.client_id
    join public.clients c on c.id=d.client_id
    where e.id=$1 and e.source_table='devis' and e.status='a_verifier'`,[sourceEventId]);
  if(r.rows.length!==1)return null;
  const x=r.rows[0];let proof;
  switch(x.template_id){
   case 'quote_accepted': if(!x.date_acceptation||x.source_version!==x.version_acceptee||x.version_acceptee!==x.version_envoyee)return null;proof={quoteAccepted:true};break;
   case 'quote_expired': if(!x.expire_le||x.date_acceptation||x.source_version!==x.version_envoyee||new Date(x.expire_le)>new Date())return null;proof={quoteExpired:true};break;
   case 'payment_client':case 'payment_admin': if(x.paiement_statut!=='paye'||!x.paiement_confirme_le||x.source_version!==x.version_acceptee||x.version_acceptee!==x.version_envoyee)return null;proof={paymentConfirmed:true};break;
   default:return null; // quote + revised are specialized and must reconcile legacy send
  }
  if(x.prix===null||!Number.isFinite(Number(x.prix))||Number(x.prix)<0)return null;
  const details={'Référence':x.reference,'Montant TTC':new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(Number(x.prix))};
  return registerCommittedEvent(tx,x.template_id,{
   entityId:x.devis_id,eventId:x.id,reference:x.reference,recipientRole:x.recipient_role,
   recipient:x.recipient_role==='admin'?'qa2@example.invalid':x.email,proof,
   variables:{prenom:x.recipient_role==='admin'?'':x.prenom,details,actionUrl:'https://example.invalid/fixture'}
  },{exclusive:true});
 });
}
