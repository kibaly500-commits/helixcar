const SOURCE=require('node:fs').readFileSync('assets/auth-session.js','utf8');
const assert=require("node:assert/strict");const vm=require("node:vm");const crypto=require("node:crypto").webcrypto;
class Storage {constructor(){this.data=new Map()} getItem(k){return this.data.get(k)??null}setItem(k,v){this.data.set(k,String(v))}removeItem(k){this.data.delete(k)} }
const shared=new Storage(), url='https://example-test.supabase.co', prefix='sb-example-test-auth-token';
let serial=0, scope=[], createdKeys=[];
function sdk(){return {createClient(url,key,{auth:o}){createdKeys.push(o.storageKey);let client={auth:{
  async signInWithPassword(data){if(data.password==='bad')return{error:{message:'Refus'}};const sess={user:{id:data.email},access_token:'access-'+(++serial),refresh_token:'refresh-'+serial};o.storage.setItem(o.storageKey,JSON.stringify(sess));return {data:{session:sess},error:null};},
  async signInWithPasskey(){return this.signInWithPassword({email:'passkey-test',password:'fake'})},
  async registerPasskey(){return {data:{id:'registered-test'}}},
  async getUser(){return {data:{user:{id:'known'}}}},
  async getSession(){return {data:{session:JSON.parse(o.storage.getItem(o.storageKey)||'null')}}},
  async signOut(opts){scope.push(opts?.scope);o.storage.removeItem(o.storageKey);return {error:null};},
  dispose(){}
}};return client;}};}
function win(temp=new Storage(),time=1000,pk=false){const refs={},docRefs={};const w={localStorage:shared,sessionStorage:temp,crypto,location:{hash:'',search:'',origin:'https://demo.invalid',href:'https://demo.invalid/index.html'},isSecureContext:true,PublicKeyCredential:function(){},navigator:{credentials:{}},HC_AUTH_PASSKEYS_READY:pk,addEventListener(n,f){refs[n]=f},removeEventListener(n,f){delete refs[n]},setInterval(cb){refs.interval=cb;return 5},clearInterval(){delete refs.interval},document:{visibilityState:'visible',addEventListener(n,f){docRefs[n]=f},removeEventListener(n){delete docRefs[n]}},open(){w.opened=true}};const fakeDate=Object.assign(class Date extends global.Date {static now(){return time;}},{});
vm.runInNewContext(SOURCE,{window:w,Date:fakeDate,URL,console});w.t=(v)=>time=v;w.emit=(k)=>refs[k]?.({isTrusted:true});w.vis=()=>docRefs.visibilitychange?.();return w;}
(async()=>{let a=win(),auth=a.HCAuthSession,ca=auth.create(sdk(),url,'anon');assert.equal(auth.isRemembered(ca),false);await auth.login(ca,false,{email:'a',password:'never-save-me'});assert.equal(shared.getItem(prefix),null);assert.ok(JSON.stringify([...a.sessionStorage.data]).includes('refresh-1'));assert.ok(!JSON.stringify([...a.sessionStorage.data]).includes('never-save-me'));
let reload=win(a.sessionStorage),cr=reload.HCAuthSession.create(sdk(),url,'anon');assert.equal((await cr.auth.getSession()).data.session.user.id,'a');
let newTab=win(),cn=newTab.HCAuthSession.create(sdk(),url,'anon');assert.equal((await cn.auth.getSession()).data.session,null);assert.notEqual(createdKeys[0],createdKeys.at(-1));
await auth.login(ca,true,{email:'a',password:'never-save-me'});assert.ok(shared.getItem(prefix));assert.deepEqual(scope,['local']);let b=win(),cb=b.HCAuthSession.create(sdk(),url,'anon');assert.equal(b.HCAuthSession.isRemembered(cb),true);assert.equal((await cb.auth.getSession()).data.session.user.id,'a');
const old=shared.getItem(prefix);const fail=await b.HCAuthSession.login(cb,false,{email:'a',password:'bad'});assert.ok(fail.error);assert.equal(shared.getItem(prefix),old);
await b.HCAuthSession.login(cb,false,{email:'b',password:'never-save-me'});assert.equal(shared.getItem(prefix),null);assert.deepEqual(scope,['local','local']);let b2=win(b.sessionStorage),cb2=b2.HCAuthSession.create(sdk(),url,'anon');assert.equal((await cb2.auth.getSession()).data.session.user.id,'b');
b2.HCAuthSession.openDocument('lettre-voiture.html',cb2);assert.ok(b2.location.href.endsWith('/lettre-voiture.html'));let expired=0;assert.equal(b2.HCAuthSession.adminIdle(cb2,true,()=>expired++),true);b2.t(1000+15*60*1000-1);b2.vis();assert.equal(expired,0);b2.t(1000+15*60*1000);b2.vis();assert.equal(expired,1);
let p=win(new Storage(),1000,true), cp=p.HCAuthSession.create(sdk(),url,'anon');assert.equal(p.HCAuthSession.canPasskeys(cp),true);await p.HCAuthSession.login(cp,false,null,true);assert.equal((await cp.auth.getSession()).data.session.user.id,'passkey-test');assert.ok((await p.HCAuthSession.registerPasskey(cp)).data.id);
let legacy=win();shared.setItem(prefix,JSON.stringify({user:{id:'legacy'}}));let cl=legacy.HCAuthSession.create(sdk(),url,'anon');assert.ok(legacy.HCAuthSession.isRemembered(cl));assert.equal((await cl.auth.getSession()).data.session.user.id,'legacy');assert.ok(!legacy.HCAuthSession.canPasskeys(cl));
console.log("PASS : choix opt-in, persistance/rechargement, isolation onglets et clés Auth, échec sans écraser, scope local, doc même onglet, admin inactivité 15min au retour, API passkey gated, legacy préservé. Mock SDK uniquement, aucun appel réseau.");
})().catch(e=>{console.error(e);process.exit(1)});