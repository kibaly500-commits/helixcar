'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),asset=fs.readFileSync(path.join(root,'assets/edl-stockage-admin-v153.js'),'utf8'),dashboard=fs.readFileSync(path.join(root,'dashboard.html'),'utf8');
const marker='<!-- Fallback exact du module assets/edl-stockage-admin-v153.js si la requête d\'asset n\'a pas abouti. -->';
const start=dashboard.indexOf('if(!window.HCEdlStockage){',dashboard.indexOf(marker)),end=dashboard.indexOf('</script>',start),fallback=dashboard.slice(start,end);
assert.ok(start>0&&end>start);assert.ok(fallback.includes(asset.trim()),'Fallback identique au module livré');
const regular={addEventListener(){}};new Function('window',asset)(regular);const instance=regular.HCEdlStockage;new Function('window',fallback)(regular);assert.equal(regular.HCEdlStockage,instance,'Le fallback ne remplace jamais le module chargé');
const absent={addEventListener(){}};new Function('window',fallback)(absent);assert.equal(typeof absent.HCEdlStockage.open,'function');
const openCode=asset.slice(asset.indexOf('async function open(row)'),asset.indexOf('root.HCEdlStockage='));
const makeOpen=Function('deps',`const {_hcNavigationRole,pilots,mount,rpc,safe,readOnly,window,form,body,status,messages}=deps;${openCode};return open`);
async function run(kind,passage){const calls=[];const ws=passage?{HCPassageStockageCodeV348:{hasAdmin:()=>true}}:{};const result=kind==='old'?{rapport:{scelle_le:'y'}}:kind==='historic'?{historique:[{}]}:{code:'OK'};
 const open=makeOpen({_hcNavigationRole:'admin',pilots:new Set(['dossier']),mount:()=>1,rpc:async(n)=>{calls.push(n);return n==='lire'?result:{code:'OK',rapport:{}}},safe:()=>true,readOnly:async()=>calls.push('readonly'),window:ws,form:async()=>calls.push('form'),body:()=>({replaceChildren(){calls.push('removed')}}),status:x=>calls.push(x),messages:{}});await open({client_id:'dossier',id:'event',clientPassage:true});return calls;}
(async()=>{const blocked=await run('new',false),allowed=await run('new',true),old=await run('old',false),history=await run('historic',false);
assert.ok(!blocked.includes('ouvrir')&&!blocked.includes('form'));assert.ok(blocked.some(v=>String(v).includes('Contrôle du code indisponible')));
assert.deepEqual(allowed,['lire','ouvrir','form']);assert.deepEqual(old,['lire','readonly']);assert.deepEqual(history,['lire','readonly']);console.log('PASS : module et fallback identiques, nouveau constat bloqué sans code, historique préservé.');})().catch(err=>{console.error(err);process.exit(1)});
