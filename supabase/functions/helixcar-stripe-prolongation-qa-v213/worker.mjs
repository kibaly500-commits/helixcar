export const PREVIEW='https://helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
const UUID=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const SESSION=/^cs_test_[a-zA-Z0-9_]+$/;
const INTENT=/^pi_[a-zA-Z0-9_]+$/;
const QA=/^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$/i;
const rpc=async(sb,n,args)=>{let r=await sb.rpc(n,args);if(r.error)throw Error('PERSISTENCE');return r.data;};
export function paymentMatches(s,r){
 return !!s&&s.livemode===false&&s.mode==='payment'&&s.status==='complete'&&s.payment_status==='paid'
  &&s.currency==='eur'&&s.amount_total===Number(r.montant)&&s.id===r.session_id&&SESSION.test(s.id)
  &&s.client_reference_id===r.id&&s.metadata?.hc_prolongation===r.id&&s.metadata?.devis_id===r.devis_id
  &&s.metadata?.client_id===r.client_id&&typeof s.payment_intent==='string'&&INTENT.test(s.payment_intent);
}
export async function handle(req,{sb,stripe,configured}){
 const origin=req.headers.get('origin'),allowed=origin===PREVIEW;
 const headers={'Content-Type':'application/json','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Vary':'Origin','Cache-Control':'no-store'};
 if(allowed)headers['Access-Control-Allow-Origin']=origin;
 const out=(body,status=200)=>new Response(JSON.stringify(body),{status,headers});
 if(req.method==='OPTIONS')return new Response(null,{status:allowed?204:403,headers});
 if(!allowed||req.method!=='POST')return out({ok:false,code:'QA_ONLY'},403);
 if(!configured||!stripe)return out({ok:false,code:'STRIPE_TEST_INDISPONIBLE'},503);
 const token=(req.headers.get('authorization')||'').replace(/^Bearer\s+/i,'').trim();if(!token)return out({ok:false,code:'UNAUTHORIZED'},401);
 try{
 const auth=await sb.auth.getUser(token);if(auth.error||!UUID.test(auth.data?.user?.id??'')||!QA.test(auth.data.user.email??''))return out({ok:false,code:'UNAUTHORIZED'},401);
 let body;try{body=await req.json()}catch{return out({ok:false,code:'BAD_REQUEST'},400);}
 if(!body||Object.keys(body).some(k=>!['prolongation_id','action'].includes(k))||!UUID.test(body.prolongation_id??'')||!['start','confirm'].includes(body.action))return out({ok:false,code:'BAD_REQUEST'},400);
 const uid=auth.data.user.id,id=body.prolongation_id;
 const r=await rpc(sb,'hc_stockage_prolongation_checkout_reserve_v213',{p_uid:uid,p_id:id,p_origin:origin});
 if(r?.code!=='OK'||r.id!==id||r.email!==auth.data.user.email||!UUID.test(r.devis_id??'')||!UUID.test(r.client_id??'')||!Number.isSafeInteger(Number(r.montant))||Number(r.montant)<=0)return out({ok:false,code:r?.code||'NON_AUTORISE'},403);
 if(r.confirme)return out({ok:true,code:'DEJA_PAYE',provider:r.provider});
 let session;
 if(r.session_id){if(!SESSION.test(r.session_id))throw Error('NON_TEST');session=await stripe.checkout.sessions.retrieve(r.session_id);}
 else{
  if(body.action==='confirm')return out({ok:false,code:'PAS_DE_SESSION'},409);
  if(Date.now()-Date.parse(r.cree_le)>23*3600000)return out({ok:false,code:'SESSION_A_VERIFIER'},409);
  const back=PREVIEW+'/dashboard.html?prolongation_paiement='+encodeURIComponent(id);
  session=await stripe.checkout.sessions.create({mode:'payment',payment_method_types:['card'],locale:'fr',client_reference_id:id,customer_email:r.email,
    success_url:back+'&resultat=retour',cancel_url:back+'&resultat=annule',
    metadata:{hc_prolongation:id,devis_id:r.devis_id,client_id:r.client_id},
    line_items:[{quantity:1,price_data:{currency:'eur',unit_amount:Number(r.montant),product_data:{name:'TEST — Supplément de prolongation HelixCar'}}}]},
    {idempotencyKey:'helixcar-prolongation-test-v213/'+id});
  if(session.livemode!==false||!SESSION.test(session.id??''))throw Error('NON_TEST');
  if(await rpc(sb,'hc_stockage_prolongation_checkout_save_v213',{p_uid:uid,p_id:id,p_session:session.id})!==true)throw Error('SESSION_SAVE');
  r.session_id=session.id;
 }
 if(session.livemode!==false||session.id!==r.session_id)throw Error('NON_TEST');
 if(session.status==='complete'){
  if(!paymentMatches(session,r))return out({ok:false,code:'PREUVE_INVALIDE'},409);
  const p=await rpc(sb,'hc_stockage_prolongation_checkout_confirm_v213',{p_uid:uid,p_id:id,p_session:session.id,p_intent:session.payment_intent,p_amount:session.amount_total,p_currency:session.currency,p_live:session.livemode});
  return out({ok:['PAYE','DEJA_PAYE'].includes(p?.code),code:p?.code,provider:'stripe_test'},['PAYE','DEJA_PAYE'].includes(p?.code)?200:409);
 }
 if(body.action==='confirm')return out({ok:false,code:'PAIEMENT_NON_CONFIRME'},409);
 if(session.status!=='open'||!session.url||new URL(session.url).origin!=='https://checkout.stripe.com')return out({ok:false,code:'SESSION_A_VERIFIER'},409);
 return out({ok:true,code:'SESSION',url:session.url});
 }catch{return out({ok:false,code:'STRIPE_TEST_INDISPONIBLE'},503);}
}
