/* Documents à compléter dans la mission, préparés uniquement en recette.
   Les droits, les versions et le contrôle final sont appliqués par les RPC. */
(function(root){
 'use strict';
 if(root.HCDocsSignes?.open)return;
 const BUCKET='demandes-documents-mission';
 const UUID=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const etats={manquant:'À transmettre',recu:'Reçu · à contrôler',a_corriger:'À corriger',valide:'Validé',annule:'Annulé'};
 const button=(txt,attr='')=>'<button type="button" class="btn btn-outline" '+attr+'>'+esc(txt)+'</button>';
 function vue(d,retours,partenaire){
   const rows=(retours||[]).filter(r=>r.demande_id===d.id&&(!partenaire||r.partenaire_id===partenaire));
   const remplaces=new Set(rows.map(r=>r.remplace_id).filter(Boolean));
   const current=rows.filter(r=>!remplaces.has(r.id)).sort((a,b)=>String(b.envoye_le).localeCompare(String(a.envoye_le)))[0]||null;
   return {...d,retours:rows,current,etat:d.annule_le?'annule':current?.etat||'manquant'};
 }
 const action=d=>['manquant','a_corriger'].includes(d.etat);
 const ouverts=rows=>(rows||[]).filter(d=>d.etat!=='annule'&&d.etat!=='valide');
 const blockers=rows=>ouverts(rows).filter(d=>d.obligatoire);
 function status(d){return etats[d.etat]||'À vérifier';}
 function date(d){return d?String(d).slice(0,10).split('-').reverse().join('/'):'';}
 async function rpc(n,args){const r=await sbAuth.rpc(n,args);if(r.error)throw Error(r.error.message);return r.data;}
 async function requestRows(filters,fetchRows=sbFetchToutePage){
   const docs=await fetchRows('demandes_documents_mission?select=id,mission_id,preparation_id,titre,consigne,echeance,obligatoire,source_chemin,cree_le,annule_le,motif_annulation&'+filters+'&order=cree_le.desc');
   const returns=[];for(let i=0;i<docs.length;i+=40){const ids=docs.slice(i,i+40).map(d=>d.id).filter(id=>UUID.test(id));if(ids.length)returns.push(...await fetchRows('retours_documents_mission?select=id,demande_id,partenaire_id,chemin,envoye_le,remplace_id,etat,commentaire,controle_le&demande_id=in.('+ids.join(',')+')'));}
   return {docs,returns};
 }
 async function charger(missions,fetchRows=sbFetchToutePage){
   const ms=(missions||[]).filter(m=>UUID.test(m.id));
   for(let i=0;i<ms.length;i+=40){
    const lot=ms.slice(i,i+40);
    try{const {docs,returns}=await requestRows('mission_id=in.('+lot.map(m=>m.id).join(',')+')',fetchRows);
      for(const m of lot)m._docsPerso=docs.filter(d=>d.mission_id===m.id).map(d=>vue(d,returns,m.convoyeur_id));
    }catch{ /* La migration optionnelle n'est pas encore présente sur toutes les versions. */ }
   }
   return missions;
 }
 function compact(m,role,actionOnly=false){
   const docs=(m._docsPerso||[]).filter(d=>d.etat!=='annule'&&(!actionOnly||action(d)));
   if(!docs.length)return '';
   const closed=missionPartenaireLectureSeule(m);
   const pending=closed?[]:docs.filter(d=>action(d)),title=role==='admin'?'Documents personnalisés':closed?'Documents complétés':'Documents à compléter';
   return '<div class="hc-doc-signe-mini"><strong>'+esc(title)+'</strong>'+docs.map(d=>'<div class="hc-doc-signe-line"><span>'+esc(d.titre)+'</span><b data-hc-sign-state="'+esc(d.etat)+'">'+esc(status(d))+'</b></div>').join('')+button(pending.length?'Ouvrir les documents':'Consulter les documents','data-hc-doc-mission="'+esc(m.id)+'"')+'</div>';
 }
 function cardAction(m){
   if(missionPartenaireLectureSeule(m))return '';
   const list=(m._docsPerso||[]).filter(action);if(!list.length)return '';
   return '<article class="hc-doc-signe-action"><div><strong>'+esc(m.reference_courte||m.reference)+'</strong><p>'+esc(list.map(d=>d.titre).join(' · '))+'</p><small>'+esc(list.some(d=>d.etat==='a_corriger')?'Correction demandée':'À compléter et renvoyer')+'</small></div>'+button('Ouvrir','data-hc-doc-mission="'+esc(m.id)+'"')+'</article>';
 }
 let dialog=null, generation=0;
 function close(){generation++;if(dialog?.open)dialog.close();dialog=null;}
 function createDialog(title){
   close();const d=document.createElement('dialog');d.className='hc-doc-signe-dialog';d.innerHTML='<header><div><h2>'+esc(title)+'</h2><p>Documents liés à cette mission</p></div><button type="button" class="btn btn-outline" data-hc-doc-close>Fermer</button></header><main>Chargement…</main>';document.body.append(d);d.querySelector('[data-hc-doc-close]').onclick=()=>d.close();d.addEventListener('close',()=>{d.remove();if(dialog===d){dialog=null;generation++;}});d.showModal();dialog=d;return d;
 }
 function valid(d,g,role){return d===dialog&&d.open&&g===generation&&currentRole===role;}
 const mime={'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png','image/webp':'webp'};
 function checked(file){if(!file||!mime[file.type]||file.size<1||file.size>10485760)throw Error('Choisissez un PDF ou une image de 10 Mo maximum.');return mime[file.type];}
 async function upload(kind,did,file){
   const ext=checked(file),session=await sbAuth.auth.getUser(),uid=session.data?.user?.id;if(!UUID.test(uid||''))throw Error('Reconnectez-vous à votre espace.');
   const path=kind+'/'+did+'/'+uid+'/'+crypto.randomUUID()+'.'+ext;
   const r=await sbAuth.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type});if(r.error)throw Error(r.error.message);return path;
 }
 async function cleanup(path){if(path)try{await sbAuth.storage.from(BUCKET).remove([path]);}catch{}}
 function notify(){root.HCNotifications?.refresh();if(currentRole==='admin')root.chargerMissionsUnifiees?.();else if(currentRole==='convoyeur'){root.loadDashboardMissionsPreview?.();root.loadMissionsConvoyeur?.();}}
 function fileName(titre,path){return String(titre).replace(/[\\/:*?"<>|]+/g,'_').slice(0,120)+'.'+(String(path).split('.').pop()||'pdf');}
 async function download(path,titre,btn,guard=()=>true){
   if(!guard())return;
   btn.disabled=true;const original=btn.textContent;btn.textContent='Téléchargement…';
   try{const r=await sbAuth.storage.from(BUCKET).download(path);if(r.error||!r.data||!guard())throw Error('Document indisponible.');const u=URL.createObjectURL(r.data);const a=document.createElement('a');a.href=u;a.download=fileName(titre,path);a.rel='noopener';document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(u),60000);}
   catch(err){btn.textContent='Réessayer';btn.title=err.message;btn.disabled=false;return;}
   btn.textContent=original;btn.disabled=false;
 }
 function formAdmin(){
   return '<form class="hc-doc-signe-form" data-doc-create><h3>Ajouter un document à compléter</h3><label>Libellé du document<input name="titre" required maxlength="120" placeholder="Ex. Bon de remise des clés"></label><label>Document source (PDF ou image)<input name="file" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" required></label><label>Consigne (facultative)<textarea name="consigne" maxlength="1000" rows="2" placeholder="Ex. Faire signer au client"></textarea></label><label>À retourner avant (facultatif)<input type="date" name="echeance"></label><label class="hc-doc-signe-check"><input name="obligatoire" type="checkbox" checked> Obligatoire avant validation finale de la mission</label><p class="hc-doc-signe-help">Le document sera disponible uniquement pour le partenaire affecté.</p><button class="btn btn-primary" type="submit">Ajouter à la mission</button><p role="status"></p></form>';
 }
 function renderCard(d,role,closed){
   const admin=role==='admin',r=d.current;let h='<article class="hc-doc-signe-card" data-doc-card="'+esc(d.id)+'"><div class="hc-doc-signe-head"><div><h3>'+esc(d.titre)+'</h3><small>'+esc(d.obligatoire?'Obligatoire':'Facultatif')+(d.echeance?' · avant le '+esc(date(d.echeance)):'')+'</small></div><span class="hc-doc-signe-badge" data-hc-sign-state="'+esc(d.etat)+'">'+esc(status(d))+'</span></div>';
   if(d.consigne)h+='<p>'+esc(d.consigne)+'</p>';
   if(d.annule_le){h+='<p>'+esc(d.motif_annulation||'Demande annulée')+'</p></article>';return h;}
   if(admin||!closed)h+='<div class="hc-doc-signe-actions">'+button(admin?'Télécharger le document source':'Télécharger le document à compléter','data-download-source')+'</div>';
   if(r){
     h+='<div class="hc-doc-signe-return"><strong>Document retourné</strong><small>Reçu le '+esc(new Date(r.envoye_le).toLocaleString('fr-FR',{timeZone:'Europe/Paris'}))+'</small>'+button('Consulter le retour signé','data-download-return')+(r.commentaire?'<p class="hc-doc-signe-comment"><strong>Correction demandée</strong><br>'+esc(r.commentaire)+'</p>':'')+'</div>';
   }
   if(!closed&&role==='convoyeur'&&action(d))h+='<form class="hc-doc-signe-form hc-doc-signe-send" data-doc-send><label>'+esc(d.etat==='a_corriger'?'Nouvelle version corrigée':'Document complété et signé')+'<input type="file" name="file" accept="application/pdf,image/jpeg,image/png,image/webp" required></label><button class="btn btn-primary" type="submit">'+esc(d.etat==='a_corriger'?'Renvoyer la correction':'Renvoyer le document signé')+'</button><p role="status"></p></form>';
   if(admin&&!closed&&d.etat==='recu')h+='<div class="hc-doc-signe-actions">'+button('Demander une correction','data-correction')+'<button type="button" class="btn btn-primary" data-validate>Valider le retour signé</button></div><div data-correction-form hidden><label>Correction demandée<textarea maxlength="1000" rows="3" placeholder="Indiquez précisément ce qui doit être corrigé"></textarea></label><button type="button" class="btn btn-primary" data-correction-send>Envoyer la demande</button><p role="status"></p></div>';
   if(admin&&!closed&&!r)h+='<details class="hc-doc-signe-cancel"><summary>Annuler cette demande</summary><label>Motif<input maxlength="200" placeholder="Ex. Le client ne le demande plus"></label>'+button('Confirmer l’annulation','data-cancel')+'<p role="status"></p></details>';
   if(admin&&d.retours.length>1)h+='<details><summary>Versions précédentes ('+(d.retours.length-1)+')</summary>'+d.retours.filter(x=>x.id!==r?.id).map(x=>'<div class="hc-doc-signe-line"><span>'+esc(date(x.envoye_le))+' · '+esc(etats[x.etat]||x.etat)+'</span>'+button('Consulter','data-version="'+esc(x.id)+'"')+'</div>').join('')+'</details>';
   return h+'</article>';
 }
 async function open(opts={}){
   const role=currentRole;if(!['admin','convoyeur'].includes(role))return;
   const mid=opts.missionId,pid=opts.preparationId;if(!UUID.test(mid||'')&&!UUID.test(pid||''))return;
   if(role!=='admin'&&!mid)return;
   const mail=opts.mailRoute||null,actor=opts.mailActor,roleMail=role==='admin'?'admin':'partenaire';
   const mailGuard=()=>!mail||(typeof opts.mailGuard==='function'&&opts.mailGuard()&&role===currentRole&&!!actor);
   const resolveMail=()=>root.HCReturnDocMailDeepLink.resolve({route:mail,db:sbAuth,roles:[roleMail],active:mailGuard});
   let exact=null;
   if(mail){
     if(!mailGuard()||mail.role!==roleMail||!mid||pid)return {kind:'denied'};
     const result=await resolveMail();if(!mailGuard()||result.kind!=='found')return {kind:mailGuard()?result.kind:'stale'};
     exact=result.context;if(exact.mission_id!==mid)return {kind:'denied'};
     const u=await sbAuth.auth.getUser();if(!mailGuard()||u.error||u.data?.user?.id!==actor)return {kind:'stale'};
   }
   const dlg=createDialog(role==='admin'?'Documents à faire compléter':'Documents à compléter'),g=generation,main=dlg.querySelector('main');
   let returning=true;
   const live=()=>valid(dlg,g,role)&&mailGuard();
   if(mail){
    const changed=()=>{if(!mailGuard()){returning=false;dlg.close();}};
    root.addEventListener('hc:role-ready',changed);root.addEventListener('hc-session-fermee',changed);
    dlg.addEventListener('close',()=>{root.removeEventListener('hc:role-ready',changed);root.removeEventListener('hc-session-fermee',changed);if(returning&&mailGuard())opts.mailReturn?.();},{once:true});
   }
   let m=exact?{id:exact.mission_id,reference:exact.reference,reference_courte:exact.reference,statut:exact.statut,validee_paiement:exact.validee_paiement,convoyeur_id:exact.convoyeur_id}:opts.mission||null;
   if(mid&&!m){
    try{if(role==='convoyeur'){m=(await lireMissionsPartenaire(window._currentConvoyeur)).find(x=>x.id===mid);}else{const response=await sbAuth.from('missions').select('id,reference,reference_courte,statut,validee_paiement,convoyeur_id').eq('id',mid).single();if(response.error)throw Error(response.error.message);m=response.data;}}
    catch{if(valid(dlg,g,role))main.textContent='Mission momentanément indisponible.';return;}
    if(!m){if(valid(dlg,g,role))main.textContent='Mission non accessible.';return;}
   }
   let disponible=false;try{if(!mail)disponible=await rpc('hc_doc_signes_disponible',{mid:mid||null,pid:pid||null});}catch{}
   let closed=exact?exact.closed||exact.historical:m&&(['annule','annulee','terminee'].includes(m.statut)||m.validee_paiement);
   if(closed&&dlg.querySelector('h2'))dlg.querySelector('h2').textContent='Documents personnalisés';
   async function rowsExact(){
     const q=await sbAuth.from('demandes_documents_mission').select('id,mission_id,preparation_id,titre,consigne,echeance,obligatoire,source_chemin,cree_le,annule_le,motif_annulation').eq('id',exact.demande_id).limit(2);
     if(!live()||q.error||q.data?.length!==1||q.data[0].id!==exact.demande_id||q.data[0].mission_id!==mid)throw Error('Document indisponible');
     const returns=[],seen=new Set();for(let start=0;start<10000;start+=100){const r=await sbAuth.from('retours_documents_mission').select('id,demande_id,partenaire_id,chemin,envoye_le,remplace_id,etat,commentaire,controle_le').eq('demande_id',exact.demande_id).order('envoye_le',{ascending:false}).order('id',{ascending:false}).range(start,start+99);if(!live()||r.error||!Array.isArray(r.data))throw Error('Retour indisponible');
       for(const x of r.data){if(x.demande_id!==exact.demande_id||!UUID.test(x.id)||seen.has(x.id))throw Error('Retour indisponible');seen.add(x.id);returns.push(x);}if(r.data.length<100)return {docs:q.data,returns};
     }throw Error('Trop de versions à lire');
   }
   async function recheckMail(write=false){
     if(!mail)return true;const r=await resolveMail();if(!live()||r.kind!=='found'||r.context.mission_id!==mid||r.context.demande_id!==exact.demande_id)throw Error('Document indisponible');
     exact=r.context;closed=exact.closed||exact.historical;
     const u=await sbAuth.auth.getUser();if(!live()||u.error||u.data?.user?.id!==actor)throw Error('Session expirée');
     if(write&&closed)throw Error('Cette version est consultable uniquement');return true;
   }
   async function paint(){
     if(!live())return false;
     try{
       if(mail)await recheckMail();
       const {docs,returns}=mail?await rowsExact():await requestRows(mid?'mission_id=eq.'+mid:'preparation_id=eq.'+pid);
       if(!live())return false;
       const items=docs.map(d=>vue(d,returns,m?.convoyeur_id));
       if(mail&&mail.kind==='retour'){
        const target=returns.find(x=>x.id===exact.retour_id);if(!target||items.length!==1)throw Error('Retour indisponible');
        if(items[0].current?.id!==target.id||exact.historical){closed=true;items[0]={...items[0],current:target,etat:target.etat};}
       }
       dlg.querySelector('header p').textContent=m?(m.reference_courte||m.reference||'Mission'):'Préparation de la mission · brouillon';
       const list=(closed?'<p class="hc-doc-signe-help">Dossier en lecture seule : les documents retournés restent consultables.</p>':'')+(items.length?'<section class="hc-doc-signe-list"><h3>'+esc(role==='admin'?'Suivi des documents':closed?'Documents complétés':'Documents attendus')+'</h3>'+items.map(d=>renderCard(d,role,closed)).join('')+'</section>':'<p class="hc-doc-signe-empty">Aucun document personnalisé pour le moment.</p>');
       const add=mail?'':role==='admin'&&!closed&&disponible?(items.length?'<details class="hc-doc-signe-add"><summary>Ajouter un autre document</summary>'+formAdmin()+'</details>':formAdmin()):role==='admin'&&!closed&&!disponible?'<p class="hc-doc-signe-help">Cette fonctionnalité est disponible uniquement pour les missions de recette.</p>':'';
       main.innerHTML=(mail&&exact.historical?'<p class="hc-doc-signe-help">Version précédente : une autre version est disponible. Ce retour reste consultable.</p>':'')+(items.length?list+add:add+list);
       const form=main.querySelector('[data-doc-create]');if(form)form.onsubmit=async e=>{
         e.preventDefault();const st=form.querySelector('[role=status]'),b=form.querySelector('[type=submit]');let path;
         b.disabled=true;st.textContent='Ajout en cours…';
         try{const id=crypto.randomUUID();path=await upload('source',id,form.elements.file.files[0]);if(!valid(dlg,g,role))throw Error('Session fermée');
           await rpc('hc_creer_demande_document',{did:id,mid:mid||null,pid:pid||null,titre:form.elements.titre.value.trim(),consigne:form.elements.consigne.value.trim()||null,echeance:form.elements.echeance.value||null,obligatoire:form.elements.obligatoire.checked,chemin:path});path=null;await paint();notify();
         }catch(err){await cleanup(path);if(valid(dlg,g,role)){st.textContent=err.message;b.disabled=false;}}
       };
       for(const d of items){
         const card=main.querySelector('[data-doc-card="'+d.id+'"]');if(!card||d.annule_le)continue;
         card.querySelector('[data-download-source]')?.addEventListener('click',e=>download(d.source_chemin,d.titre,e.currentTarget,live));
         card.querySelector('[data-download-return]')?.addEventListener('click',e=>download(d.current.chemin,d.titre+'-signe',e.currentTarget,live));
         card.querySelectorAll('[data-version]').forEach(b=>b.onclick=()=>{const r=d.retours.find(r=>r.id===b.dataset.version);if(r)download(r.chemin,d.titre+'-ancienne-version',b,live)});
         const send=card.querySelector('[data-doc-send]');if(send)send.onsubmit=async e=>{
           e.preventDefault();const b=send.querySelector('[type=submit]'),st=send.querySelector('[role=status]');let path;b.disabled=true;st.textContent='Envoi en cours…';
           try{await recheckMail(true);const rid=crypto.randomUUID();path=await upload('retour',d.id,send.elements.file.files[0]);if(!live())throw Error('Session fermée');await recheckMail(true);
            await rpc('hc_retour_document',{did:d.id,rid,chemin:path});path=null;await paint();notify();
           }catch(err){await cleanup(path);if(valid(dlg,g,role)){st.textContent=err.message;b.disabled=false;}}
         };
         async function decide(decision,comment,btn,statusArea){
           btn.disabled=true;try{await recheckMail(true);await rpc('hc_controler_retour_document',{rid:d.current.id,decision,commentaire:comment||null});await paint();notify();}
           catch(err){if(statusArea)statusArea.textContent=err.message;else alert(err.message);btn.disabled=false;}
         }
         card.querySelector('[data-validate]')?.addEventListener('click',e=>decide('valide',null,e.currentTarget,null));
         card.querySelector('[data-correction]')?.addEventListener('click',()=>{const f=card.querySelector('[data-correction-form]');f.hidden=false;f.querySelector('textarea').focus();});
         card.querySelector('[data-correction-send]')?.addEventListener('click',e=>{const f=card.querySelector('[data-correction-form]');decide('a_corriger',f.querySelector('textarea').value.trim(),e.currentTarget,f.querySelector('[role=status]'));});
         card.querySelector('[data-cancel]')?.addEventListener('click',async e=>{const b=e.currentTarget,zone=card.querySelector('.hc-doc-signe-cancel');b.disabled=true;try{await rpc('hc_annuler_demande_document',{did:d.id,motif:zone.querySelector('input').value.trim()});await paint();notify();}catch(err){zone.querySelector('[role=status]').textContent=err.message;b.disabled=false;}});
       }
       return true;
     }catch(err){if(live())main.textContent='Documents personnalisés momentanément indisponibles. '+(mail?'Réessayez.':err.message||'Réessayez.');return false;}
   }
   const painted=await paint();if(mail){if(!live()||!painted){returning=false;if(dlg.open)dlg.close();return {kind:mailGuard()?'technical':'stale'};}return {kind:'found'};}
 }
 root.HCDocsSignes={vue,status,action,ouverts,blockers,charger,compact,cardAction,open};
 if(typeof module==='object')module.exports=root.HCDocsSignes;
 if(typeof document!=='undefined'){
  document.addEventListener('click',e=>{const b=e.target.closest('[data-hc-doc-mission]');if(!b)return;e.preventDefault();open({missionId:b.dataset.hcDocMission});});
  root.addEventListener('hc-session-fermee',close);
 }
})(typeof window==='object'?window:globalThis);
