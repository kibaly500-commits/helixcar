const QA='helixcarpro+qa-mail-v44-2031@gmail.com';
const EVENT=new Map(Object.entries({
 'email.sent':'sent','email.delivery_delayed':'delayed','email.delivered':'delivered',
 'email.bounced':'bounced','email.complained':'complained','email.failed':'failed','email.suppressed':'suppressed'
}));
const MAX=128*1024;
const encoder=new TextEncoder();
const decode64=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
async function readBounded(req){
 const reader=req.body?.getReader();
 if(!reader)return new Uint8Array();
 let n=0,parts=[];
 try{
  while(true){let {value,done}=await reader.read();if(done)break;n+=value.length;if(n>MAX){await reader.cancel();return null;}parts.push(value);}
 }finally{reader.releaseLock();}
 const result=new Uint8Array(n);let off=0;for(let p of parts){result.set(p,off);off+=p.length;}return result;
}
export async function verify({id,timestamp,signature,body,secret,now=Date.now()}){
 try{
  if(!id||id.length>200||!/^[A-Za-z0-9_-]+$/.test(id)||!/^\d{10}$/.test(timestamp||'')||
    Math.abs(now/1000-Number(timestamp))>300||!signature||signature.length>2000||!secret?.startsWith('whsec_'))return false;
  const key=await crypto.subtle.importKey('raw',decode64(secret.slice(6)),{name:'HMAC',hash:'SHA-256'},false,['verify']);
  const prefix=encoder.encode(id+'.'+timestamp+'.'), message=new Uint8Array(prefix.length+body.length);
  message.set(prefix);message.set(body,prefix.length);
  for(const entry of signature.split(/\s+/)){
   if(!entry.startsWith('v1,'))continue;
   try{const sig=decode64(entry.slice(3));if(sig.length===32&&await crypto.subtle.verify('HMAC',key,sig,message))return true;}catch{}
  }
 }catch{}
 return false;
}
const reply=(status)=>new Response(null,{status});
export async function handleWebhook(req,{secret,record,now=Date.now()}){
 if(req.method!=='POST')return reply(405);
 // Fail closed until Resend signing secret is configured via the project dashboard.
 if(!secret?.startsWith('whsec_'))return reply(503);
 const id=req.headers.get('svix-id'),timestamp=req.headers.get('svix-timestamp'),signature=req.headers.get('svix-signature');
 if(!id||!timestamp||!signature)return reply(401);
 if(Number(req.headers.get('content-length'))>MAX)return reply(413);
 let body;try{body=await readBounded(req);}catch{return reply(400);}
 if(!body)return reply(413);
 if(!await verify({id,timestamp,signature,body,secret,now}))return reply(401);
 let event;try{event=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(body));}catch{return reply(400);}
 const type=EVENT.get(event?.type),to=event?.data?.to;
 // Ignore all non-QA and unrequested event types, without logging body/subject/address.
 if(!type||!Array.isArray(to)||to.length!==1||to[0]!==QA)return reply(200);
 const provider=event?.data?.email_id, time=event?.created_at;
 if(typeof provider!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(provider)||
   typeof time!=='string'||!Number.isFinite(Date.parse(time)))return reply(400);
 try{await record({p_event_id:id,p_provider_id:provider,p_type:type,p_time:new Date(time).toISOString(),p_recipient:QA});}
 catch{return reply(503);}
 return reply(200);
}
