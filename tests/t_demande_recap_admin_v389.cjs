const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const api=require('../assets/request-deeplink-v362.js');
const ID='b3ae6bb6-df4d-4a4d-a268-1a7ad567f0b9',REF='HC-2027-7821',other='11111111-2222-4333-8444-555555555555';
const vehicle=(i=1)=>({id:'10000000-0000-4000-8000-'+String(i).padStart(12,'0'),dossier_id:ID,position:i});
const rows={clients:[{id:ID,numero_client:REF}],vehicules:[vehicle()],devis:[{id:other,client_id:ID}],informations_demande:[{cle:'km',statut:'validee'}]};
let tests=0;function eq(a,b){assert.deepEqual(a,b);tests++}
function dbFactory(overrides={},activeCb=()=>{}){
 let log=[],counts={};function answer(name,params){counts[name]=(counts[name]||0)+1;log.push([name,...params]);activeCb(name);const handler=overrides[name],result=typeof handler==='function'?handler(counts[name],params):handler||{data:rows[name],error:null};return Promise.resolve(result)}
 const db={from(name){const args=[];const q={select(x){args.push(['select',x]);return q;},eq(k,v){args.push(['eq',k,v]);return q;},order(k,v){args.push(['order',k,v]);return q;},range(a,b){args.push(['range',a,b]);return answer(name,args)},limit(n){args.push(['limit',n]);return answer(name,args)}};return q;},rpc(name,p){return answer(name,[p]);}};
 return {db,log,counts};
}
const run=(o={},active=()=>true)=>{let mock=dbFactory(o);return api.adminRecap({id:ID,ref:REF,db:mock.db,active,wait:async()=>{}}).then(result=>({result,...mock}));};
(async()=>{
 let r=await run();eq(r.result.kind,'found');eq(r.result.client.id,ID);eq(r.result.vehicles,rows.vehicules);eq(r.result.devis,rows.devis[0]);eq(r.result.infos,rows.informations_demande);
 eq(r.log.map(x=>x[0]),['clients','vehicules','devis','informations_demande']);
 eq(r.log[0][2],['eq','id',ID]);eq(r.log[1][2],['eq','dossier_id',ID]);eq(r.log[2][2],['eq','client_id',ID]);eq(r.log[3][1],{p_client_id:ID});
 r=await run({clients:{data:[]}});eq(r.result.kind,'denied');eq(r.log.length,1);
 r=await run({clients:{data:[{id:other,numero_client:REF}]}});eq(r.result.kind,'denied');
 r=await run({clients:{data:[{id:ID,numero_client:'HC-2027-8888'}]}});eq(r.result.kind,'denied');
 r=await run({vehicules:{data:[{...vehicle(),dossier_id:other}]}});eq(r.result.kind,'denied');eq(r.log.length,2);
 r=await run({vehicules:{data:[vehicle(),vehicle()]}});eq(r.result.kind,'denied');
 r=await run({devis:{data:[{id:other,client_id:other}]}});eq(r.result.kind,'denied');eq(r.log.length,3);
 r=await run({devis:{data:[]},vehicules:{data:[]}});eq(r.result.kind,'found');eq(r.result.devis,null);
 r=await run({clients:n=>n===1?{error:{message:'Failed to fetch'},status:0}:{data:rows.clients}});eq(r.result.kind,'found');eq(r.counts.clients,2);
 r=await run({vehicules:()=>({error:{message:'Service unavailable'},status:503})});eq(r.result,{kind:'technical',stage:'vehicules'});eq(r.counts.vehicules,3);
 r=await run({clients:()=>({error:{message:'Permission denied',code:'42501'},status:403})});eq(r.result.kind,'technical');eq(r.counts.clients,1);
 r=await run({},()=>false);eq(r.result.kind,'denied');eq(r.log.length,0);
 let active=true;let m=dbFactory({},name=>{if(name==='clients')active=false});let x=await api.adminRecap({id:ID,ref:REF,db:m.db,active:()=>active,wait:async()=>{}});eq(x.kind,'stale');eq(m.log.length,1);
 r=await run({vehicules:(n,args)=>({data:n===1?Array.from({length:100},(_,i)=>vehicle(i+1)):[vehicle(101)]})});eq(r.result.vehicles.length,101);eq(r.log.filter(x=>x[0]==='vehicules').map(x=>x.at(-1)),[['range',0,99],['range',100,199]]);
 const dash=fs.readFileSync(__dirname+'/../dashboard.html','utf8'),index=fs.readFileSync(__dirname+'/../index.html','utf8'),source=fs.readFileSync(__dirname+'/../assets/request-deeplink-v362.js','utf8').trim();
 eq(dash.includes(source),true);eq(index.includes(source),true);eq(dash.includes("if(!ouvertureDirecteAdmin&&!ouvertureDirecteMission&&!ouvertureDirecteCompte&&!ouvertureDirecteFacture&&!ouvertureDirectePiece)showPage("),true);
 eq(dash.includes("showPage('admin-devis',{cibleDemandeAdmin:result.id})"),true);eq(dash.includes("await ouvrirFicheDemande(result.id,active,r.ref)"),true);
 const fn=dash.slice(dash.indexOf('async function ouvrirFicheDemande'),dash.indexOf('function _rendreFicheDemande'));
 eq(fn.includes("HCRequestDeepLink.adminRecap"),true);eq(fn.includes("sbFetch"),false);eq(fn.includes("Réessayer cette demande"),true);eq(dash.includes("if(_hcListeDemandesPartielle)majBadgeDemandes(true)"),true);
 console.log(tests+' PASS / 0 FAIL');
})().catch(e=>{console.error(e);process.exit(1)});
