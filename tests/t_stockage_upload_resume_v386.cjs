const {photoTransfer}=require('../assets/edl-stockage-admin-v153.js');
const assert=require('node:assert/strict');
let pass=0;function check(x,m){assert.ok(x,m);pass++}
const blob=s=>new Blob([s],{type:'image/jpeg'}),fail=Object.assign(new TypeError('Failed to fetch'),{name:'StorageUnknownError'}),conflict={statusCode:'409'};
const construct=(upload,download=async()=>({error:{statusCode:404}}),safe=()=>true)=>{let calls=[],reads=[],cache=new Map(),num=0;
 const t=photoTransfer({upload:async(p,f,o)=>{calls.push({p,f,o});return upload(p,f,o,calls.length)},download:async(p)=>{reads.push(p);return download(p)}},'id',cache,{safe,pause:async()=>{},uuid:()=>String(++num)});
 return {t,calls,reads,cache}
};
(async()=>{
let a=blob('test-image-a'),b=blob('test-image-b');
let s=construct(async()=>({data:{}}));
let p=await s.t('avant',a);check(p==='id/avant-1.jpg','path');check(s.calls[0].o.upsert===false,'immutable');check(await s.t('avant',a)===p,'reuse');check(s.calls.length===1,'no repeat');let q=await s.t('avant',b);check(q==='id/avant-2.jpg'&&q!==p,'replaced file new path');
s=construct(async(p,f,o,n)=>n===1?{error:fail}:{data:{}});p=await s.t('avant',a);check(s.calls.length===2,'bounded retry');check(s.calls[0].p===s.calls[1].p,'same path');check(s.reads.length===1,'ambiguous checked');
s=construct(async()=>({error:fail}),async()=>({data:a}));p=await s.t('avant',a);check(s.calls.length===1,'lost response verified');check(await s.t('avant',a)===p,'cache recovered');
s=construct(async()=>({error:fail}),async()=>({data:b}));await assert.rejects(s.t('avant',a),/ne correspond pas/);pass++;check(s.calls.length===1,'mismatch not overwritten');
s=construct(async(p,f,o,n)=>n<4?{error:fail}:{data:{}});await assert.rejects(s.t('avant',a),/Face avant/);pass++;check(s.calls.length===3,'max attempts');p=await s.t('avant',a);check(s.calls.length===4,'manual resume');check(s.calls.every(c=>c.p===p),'same immutable path');
s=construct(async(p,f,o,n)=>n===1?{error:fail}:{error:conflict},async()=>s.reads.length===1?{error:{statusCode:404}}:{data:a});p=await s.t('avant',a);check(s.calls.length===2,'409 recovery exact');check(s.reads.length===2,'verify bytes');
s=construct(async()=>({error:{statusCode:403}}));await assert.rejects(s.t('avant',a),/Face avant/);pass++;check(s.calls.length===1&&s.reads.length===0,'no retry permission denial');
let safe=true;s=construct(async()=>{safe=false;return{data:{}}},undefined,()=>safe);await assert.rejects(s.t('avant',a),/interrompu/);pass++;check(s.calls.length===1,'session guard');
s=construct(async()=>({data:{}}));let png=new Blob(['sig'],{type:'image/png'});check((await s.t('signature',png)).endsWith('.png'),'signature format');check((await s.t('avant',a)).endsWith('.jpg'),'jpeg format');
console.log(pass+' PASS / 0 FAIL');})().catch(e=>{console.error(e);process.exit(1)});
