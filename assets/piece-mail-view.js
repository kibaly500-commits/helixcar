/* Fiche ciblée d'une pièce privée. Les actions ne partent qu'après un clic et une seconde vérification. */
(function(){
'use strict';
if(window.HCPieceMail?.open)return;
let current=null;
const ext=Object.freeze({'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png','image/webp':'webp'});
const labels=Object.freeze({recu:'Reçu',valide:'Validé',a_corriger:'À corriger',remplace:'Version remplacée'});
function el(tag,text,cls){const x=document.createElement(tag);if(text!=null)x.textContent=text;if(cls)x.className=cls;return x;}
function button(text){const b=el('button',text,'btn btn-outline');b.type='button';return b;}
function link(text,href){const a=el('a',text,'btn btn-outline');a.href=href;return a;}
function open({route,db,actor,guard,onReturn}){
 const api=window.HCPieceMailDeepLink;
 const valid=()=>!!route?.valid&&typeof guard==='function'&&guard()&&!!actor;
 if(!valid())return Promise.resolve({kind:'denied'});
 return run();
 async function run(){
  const initial=await api.resolve({route,db,roles:[route.role],active:valid});
  if(!valid()||initial.kind!=='found')return {kind:valid()?initial.kind:'stale'};
  current?.dispose();
  const dialog=el('dialog',null,'hc-suivi hc-suivi-client'),head=el('header'),title=el('h2','Document du dossier'),close=button('Fermer'),body=el('div',null,'hc-suivi-content');
  dialog.setAttribute('aria-label','Document du dossier');head.append(title,close);dialog.append(head,body);document.body.append(dialog);
  const target={dialog,dispose(){target.returning=false;if(dialog.open)dialog.close();else dialog.remove();},returning:true};
  current=target;const active=()=>current===target&&dialog.open&&valid();
  const finish=()=>{window.removeEventListener('hc:role-ready',roleChanged);window.removeEventListener('hc-session-fermee',roleChanged);dialog.remove();if(current===target)current=null;if(target.returning&&valid())onReturn?.();};
  const roleChanged=()=>{if(!valid())target.dispose();};
  window.addEventListener('hc:role-ready',roleChanged);window.addEventListener('hc-session-fermee',roleChanged);dialog.addEventListener('close',finish,{once:true});close.onclick=()=>dialog.close();dialog.showModal();
  function controls(result,note=''){
   if(!active())return false;
   const c=result.context,p=result.piece,allow=api.actions(result,route.role,actor);
   const recap=el('div',null,'hc-doc-context-recap');recap.append(el('strong',c.reference),el('span','Pièce sélectionnée'));
   const card=el('article',null,'card');card.dataset.pieceCard=p.id;
   card.append(el('strong',p.libelle||p.nom||'Document'),el('p',(c.replaced?'Version remplacée':labels[p.etat])+(c.closed?' · Consultation uniquement':'')+' · '+(p.auteur_role||'Document')));
   if(p.commentaire)card.append(el('p',p.commentaire,'hc-correction'));
   const actions=el('div',null,'hc-suivi-actions'),status=el('p',note);status.setAttribute('role','status');
   const consult=button('Consulter');actions.append(consult);
   let busy=false;
   async function fresh(){
    if(!active())throw Error('Session expirée');
    const r=await api.resolve({route,db,roles:[route.role],active});
    if(!active()||r.kind!=='found')throw Error('Document indisponible');
    const u=await db.auth.getUser();if(!active()||u.error||u.data?.user?.id!==actor)throw Error('Session expirée');
    return r;
   }
   function fail(){if(active())status.textContent='Action indisponible. Actualisez ou réessayez.';}
   async function locked(action){if(busy||!active())return;busy=true;try{await action();}catch(e){fail();}finally{busy=false;}}
   consult.onclick=()=>locked(async()=>{
    const r=await fresh(),p=r.piece;
    const resp=await db.from('pieces_mission').select('id,client_id,mission_id,chemin').eq('id',p.id).limit(2);
    if(!active()||resp.error||resp.data?.length!==1)throw Error('Document indisponible');
    const file=resp.data[0];if(file.id!==p.id||file.client_id!==p.client_id||file.mission_id!==p.mission_id||typeof file.chemin!=='string'||!file.chemin.startsWith(p.client_id+'/'))throw Error('Fichier indisponible');
    const signed=await db.storage.from('pieces-missions').createSignedUrl(file.chemin,120);
    if(!active()||signed.error||!signed.data?.signedUrl)throw Error('Document indisponible');
    const a=link('Ouvrir le document',signed.data.signedUrl);a.target='_blank';a.rel='noopener noreferrer';consult.replaceWith(a);
   });
   async function decision(etat,motif){
    const r=await fresh(),rights=api.actions(r,route.role,actor);if(etat==='valide'?!rights.validate:!rights.correction)throw Error('Document modifié');
    const res=await db.from('pieces_mission').update({etat,commentaire:motif}).eq('id',p.id).eq('etat',r.piece.etat).select('id,etat').maybeSingle();
    if(!active()||res.error||res.data?.id!==p.id||res.data?.etat!==etat)throw Error('Décision indisponible');
    const next=await fresh();if(active())controls(next,etat==='valide'?'Document validé.':'Correction demandée.');
   }
   if(allow.validate){const b=button('Valider');b.onclick=()=>locked(()=>decision('valide',null));actions.append(b);}
   if(allow.correction){
    const b=button(p.etat==='a_corriger'?'Modifier la demande de correction':'Demander une correction');actions.append(b);
    const form=el('form'),label=el('label','Motif de la correction'),input=el('textarea');input.required=true;input.maxLength=500;input.value=p.etat==='a_corriger'?(p.commentaire||''):'';label.append(input);
    const send=button('Envoyer la demande'),cancel=button('Annuler');send.type='submit';form.append(label,send,cancel);form.hidden=true;b.onclick=()=>{form.hidden=false;input.focus();};cancel.onclick=()=>{form.hidden=true;};
    form.onsubmit=e=>{e.preventDefault();const motif=input.value.trim();if(motif.length<3||motif.length>500){status.textContent='Indiquez le motif de correction.';return;}locked(()=>decision('a_corriger',motif));};card.append(form);
   }
   if(allow.revision){
    const b=button('Renvoyer le document corrigé'),form=el('form',null,'hc-doc-upload'),label=el('label','Choisir la version corrigée'),file=el('input');file.type='file';file.accept='application/pdf,image/jpeg,image/png,image/webp';file.required=true;label.append(file);
    const send=button('Envoyer la correction'),cancel=button('Annuler');send.type='submit';form.hidden=true;form.append(el('p','La nouvelle version restera liée au document initial.'),label,send,cancel);b.onclick=()=>{form.hidden=false;};cancel.onclick=()=>{form.hidden=true;file.value='';};actions.append(b);card.append(form);
    form.onsubmit=e=>{e.preventDefault();locked(async()=>{
     const f=file.files?.[0];if(!f||f.size<1||f.size>10485760||!Object.hasOwn(ext,f.type)){status.textContent='Choisissez un PDF ou une image de 10 Mo maximum.';return;}
     const r=await fresh();if(!api.actions(r,route.role,actor).revision)throw Error('Correction indisponible');
     const p=r.piece;const path=p.client_id+'/'+actor+'/'+crypto.randomUUID()+'.'+ext[f.type];
     let uploaded=false;
     try{
      const up=await db.storage.from('pieces-missions').upload(path,f,{upsert:false,contentType:f.type});
      if(up.error)throw up.error;uploaded=true;if(!active())throw Error('Session expirée');
      const check=await fresh();if(!api.actions(check,route.role,actor).revision)throw Error('Correction indisponible');
      const insert={client_id:p.client_id,mission_id:p.mission_id,nom:f.name.slice(0,180),chemin:path,auteur_role:route.role==='client'?'client':'convoyeur',categorie:p.categorie,partage_client:false,partage_partenaire:false,obligatoire:p.obligatoire===true,remplace_piece_id:p.id};
      if(route.role==='client')insert.libelle=String(p.libelle||p.nom||'Document corrigé').trim().slice(0,100)||'Document corrigé';
      if(r.titre){
       if(!check.titre||check.titre.piece_id!==r.titre.piece_id||check.titre.vehicule_id!==r.titre.vehicule_id||check.titre.lot!==r.titre.lot||check.titre.devis_id!==r.titre.devis_id||check.titre.version!==r.titre.version)throw Error('La pièce sélectionnée a changé');
       const result=await db.rpc('hc_titre_mail_corriger_v406',{p_piece:p.id,p_nom:f.name.slice(0,180),p_chemin:path});
       if(result.error)throw result.error;uploaded=false;if(!active())return;if(typeof result.data!=='string'||!result.data)throw Error('Confirmation indisponible');
      }else{
       const result=await db.from('pieces_mission').insert(insert).select('id,remplace_piece_id').single();
       if(result.error)throw result.error;uploaded=false;if(!active())return;
       if(!result.data?.id||result.data.remplace_piece_id!==p.id)throw Error('Confirmation indisponible');
      }
      const next=await fresh();if(active())controls(next,'Correction transmise. La version initiale est conservée.');
     }catch(e){if(uploaded&&valid())await db.storage.from('pieces-missions').remove([path]).catch(()=>{});throw e;}
    });};
   }
   if(allow.mission&&c.mission_id)actions.append(link('Voir la prestation', 'dashboard.html?mission_'+route.role+'='+encodeURIComponent(c.mission_id)));
   if(c.replaced)status.textContent=note||'Une nouvelle version a été transmise. Cette pièce reste consultable.';
   card.append(actions,status);body.replaceChildren(recap,card);return true;
  }
  controls(initial);return {kind:'found'};
 }
}
window.HCPieceMail=Object.freeze({open});
})();
