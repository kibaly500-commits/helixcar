/*
 * Server-side adapter for isolated recipe. Not a real Edge Function/deployable code.
 * Identity comes from trusted session verification, subject/role from server data.
 * Tests wire a fake identity provider, not a production consent/signature provider.
 */
export function createContractRecipe({db,verifySession,verifySimulatedProof}) {
  if(typeof verifySession!=='function'||typeof verifySimulatedProof!=='function') throw Error('Missing trusted services');
  const funcs=new Set(['offer','accept','own_copy']);
  const invoke=async(fn,args)=> {
    if(!funcs.has(fn)) throw Error('Not exposed');
    const r=await db.query('select hc_contract_recette.'+fn+'('+args.map((_,i)=>'$'+(i+1)).join(',')+') result',args);
    return r.rows[0].result;
  };
  const rep=(status,data)=>new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'}});
  const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
  return async request=>{
    if(request.method!=='POST') return rep(405,{ok:false,code:'METHOD'});
    const identity=await verifySession(request.headers.get('authorization')||'');
    if(!identity||!uuid(identity.uid)||!['client','partenaire'].includes(identity.role)||identity.permanent!==true)
      return rep(401,{ok:false,code:'AUTH'});
    let body;
    try{body=await request.json();}catch{return rep(400,{ok:false,code:'BODY'});}
    if(!body||typeof body!=='object'||Array.isArray(body))return rep(400,{ok:false,code:'BODY'});
    // Never trust a client-supplied identity, role, proof date, signer name, version or release status.
    try{
      if(body.action==='offer'){
        if(identity.role==='client'&&!uuid(body.quoteId))return rep(400,{ok:false,code:'QUOTE'});
        if(identity.role==='partenaire'&&(typeof body.scope!=='string'||body.scope.length>64))return rep(400,{ok:false,code:'SCOPE'});
        const data=await invoke('offer',[identity.uid,identity.role,identity.role==='client'?body.quoteId:null,identity.role==='partenaire'?body.scope:null]);
        return rep(200,{ok:true,...data});
      }
      if(body.action==='accept'){
        if(!uuid(body.offerId)||typeof body.hash!=='string'||!/^[a-f0-9]{64}$/.test(body.hash)||body.explicit!==true)
          return rep(400,{ok:false,code:'CONSENT'});
        // The verifier must independently validate a one-use proof bound to this signer,
        // presented offer and PDF hash. Do not treat a string assertion as a signature.
        const proof=await verifySimulatedProof({identity,offerId:body.offerId,hash:body.hash,opaqueProof:body.proof});
        if(!proof||proof.simulation!==true||typeof proof.event!=='string'||!proof.event.startsWith('recette:')||proof.uid!==identity.uid||proof.offerId!==body.offerId||proof.hash!==body.hash)
          return rep(403,{ok:false,code:'PROOF'});
        const acceptanceId=await invoke('accept',[identity.uid,body.offerId,body.hash,true,'J’accepte explicitement ce document de simulation',proof.event,proof.verifiedAt]);
        return rep(200,{ok:true,status:'simulation_only',acceptanceId,copyPrepared:true});
      }
      if(body.action==='copy'){
        if(!uuid(body.acceptanceId))return rep(400,{ok:false,code:'COPY'});
        const data=await invoke('own_copy',[identity.uid,body.acceptanceId]);
        return rep(200,{ok:true,...data});
      }
      // admin release, checkout and mission assignment are NOT browser-facing methods.
      return rep(400,{ok:false,code:'ACTION'});
    }catch(error){
      // Avoid leaking database internals or existence of other users' documents.
      return rep(409,{ok:false,code:'CONTRACT_UNAVAILABLE'});
    }
  };
}
