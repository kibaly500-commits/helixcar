/* État des lieux stockage admin — candidat V153, recette explicite. Ne confirme aucune remise de clés. */
(function(root){
'use strict';
const BUCKET='edl-stockage-admin-v153';
const LABELS={avant:'Face avant',arriere:'Face arrière',gauche_avant:'Côté gauche avant',gauche_arriere:'Côté gauche arrière',droite_avant:'Côté droit avant',droite_arriere:'Côté droit arrière',habitacle:'Habitacle',coffre:'Coffre',compteur:'Compteur',vin:'Numéro de châssis',cles:'Clés',carte_grise:'Carte grise',dommage:'Dommage / anomalie',signature:'Signature à l’écran (recette)'};
const BASE=Object.keys(LABELS).slice(0,11);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
const phase=r=>['avant_stockage','retour_reception'].includes(r?.plan?.kind)?'Réception':'Restitution / livraison';
const path=(id,slot,uuid,ext)=>id+'/'+slot+'-'+uuid+'.'+ext;
function slots(d){return [...BASE,...(d.carte_grise&&d.carte_grise!=='non_remise'?['carte_grise']:[]),...(d.etat==='anomalies'?['dommage']:[]),...(d.signature_mode==='specimen'?['signature']:[])];}
function validate(d,selected){
 if(!/^\d{1,7}$/.test(d.km)||!/^\d{1,2}$/.test(d.cles))return 'Renseignez le kilométrage et le nombre de clés.';
 if(!['sans_anomalie','anomalies'].includes(d.etat)||!['original','copie','non_remise'].includes(d.carte_grise))return 'Renseignez l’état du véhicule et la carte grise.';
 if(d.etat==='anomalies'&&!d.observations?.trim())return 'Décrivez les anomalies constatées.';
 if(!d.personne?.trim()||!d.autorisation_verifiee||!d.constat_physique)return 'Identité, autorisation et présence physique doivent être vérifiées.';
 if(!['specimen','refus','absence'].includes(d.signature_mode)||(d.signature_mode!=='specimen'&&!d.signature_motif?.trim()))return 'Précisez la signature ou son absence.';
 const missing=slots(d).filter(k=>!selected.has(k));return missing.length?'Photos manquantes : '+missing.map(k=>LABELS[k]).join(', ')+'.':'';
}
// One immutable path per selected File. Do not send previously acknowledged photos again.
function photoTransfer(storage,reportId,cache,{safe=()=>true,pause=(ms)=>new Promise(resolve=>setTimeout(resolve,ms)),uuid=()=>crypto.randomUUID()}={}){
 const aborted=()=>{if(!safe())throw Error('Transfert interrompu.');};
 const statusOf=e=>Number(e?.statusCode??e?.status??0);
 const transient=e=>e instanceof TypeError||e?.name==='StorageUnknownError'||e?.name==='AbortError'||[408,429,500,502,503,504].includes(statusOf(e));
 const identical=async(a,b)=>{if(!a||!b||a.size!==b.size)return false;const x=new Uint8Array(await a.arrayBuffer()),y=new Uint8Array(await b.arrayBuffer());return x.every((v,i)=>v===y[i]);};
 return async(k,file)=>{
  aborted();let entry=cache.get(k);
  if(!entry||entry.file!==file){entry={file,path:path(reportId,k,uuid(),file.type==='image/png'?'png':'jpg'),done:false,attempted:false};cache.set(k,entry);}
  if(entry.done)return entry.path;
  let last;
  for(let n=0;n<3;n++){
   aborted();const hadAttempt=entry.attempted;entry.attempted=true;let response;
   try{response=await storage.upload(entry.path,file,{contentType:file.type,upsert:false});}catch(e){response={error:e};}
   aborted();if(!response.error){entry.done=true;return entry.path;}
   last=response.error;
   // If a server committed the object but its response was lost, verify exact bytes before reuse.
   if(transient(last)||(hadAttempt&&statusOf(last)===409)){
    let check;try{check=await storage.download(entry.path);}catch(e){check={error:e};}
    aborted();const same=!check?.error&&await identical(file,check?.data);aborted();if(same){entry.done=true;return entry.path;}
    if(!check?.error&&check?.data)throw Error('La photo conservée ne correspond pas au fichier choisi. Remplacez cette photo.');
   }
   if(!transient(last)||n===2)break;
   await pause([400,1000][n]);
  }
  throw Error('Enregistrement impossible : '+LABELS[k]+'. Réessayez sans quitter le constat ; les photos déjà conservées ne seront pas renvoyées.');
 };
}
const api={LABELS,BASE,slots,validate,path,phase,esc,photoTransfer};
if(typeof module==='object'&&module.exports){module.exports=api;return;}
let pilots=new Set(),session=0,dialog=null,zoom=null,urls=[],busy=false;
function safe(c){return c===session&&_hcNavigationRole==='admin';}
async function rpc(name,args){const v=await sbAuth.rpc('hc_edl_stockage_'+name+'_v153',args);if(v.error)throw Error('État des lieux indisponible. Actualisez le planning.');return v.data;}
async function load(){const tick=session;for(let attempt=0;attempt<2;attempt++){if(!safe(tick))return false;try{const d=await rpc('pilotes',{});if(!safe(tick))return false;if(!Array.isArray(d))throw Error('Réponse non vérifiable');pilots=new Set(d);return true;}catch{if(!safe(tick))return false;}}if(safe(tick))pilots.clear();return false;}
function canOpen(row){return _hcNavigationRole==='admin'&&pilots.has(row.client_id);}
function button(row){if(!canOpen(row))return '';const integrated=row.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(row);return '<div class="hc-prep-toolbar hces-planning-action" style="align-items:center;gap:8px"><button type="button" class="btn '+(integrated?'btn-outline':'btn-primary')+'" data-planning-action="edl_stockage">'+(integrated?'État des lieux, code et clés · ':'État des lieux · ')+esc(phase(row))+'</button><small style="align-self:center;line-height:1.25;padding:0 6px;text-align:left">Privé · Administration uniquement</small></div>';}
const messages={PRECONTROLE_REQUIS:'Le contrôle du code doit être validé avant de signer et sceller le constat.',NON_CIBLE:'Ce rendez-vous n’est pas dans la recette autorisée.',RECEPTION_A_CONTROLER:'Le constat de réception de ce même véhicule doit être vérifié avant la restitution.',PASSAGE_FUTUR:'Le rendez-vous n’a pas encore commencé.',PASSAGE_HISTORIQUE:'Ce rendez-vous est historique. Aucun constat rétroactif.',DOSSIER_A_REVALIDER:'Le dossier a changé. Faites-le vérifier avant de poursuivre.',PREPARATION_A_REVALIDER:'La préparation a changé. Actualisez le dossier.',DONNEES_INCOMPLETES:'Les renseignements sont incomplets.',PHOTOS_INCOMPLETES:'Toutes les photos obligatoires sont nécessaires.',PHOTO_ABSENTE:'Une photo n’a pas été conservée.',PHOTO_INVALIDE:'Une photo ne correspond pas au constat.',BROUILLON_AUTRE_ADMIN:'Un autre administrateur a ouvert ce constat.',VEHICULE_A_PRECISER:'Modèle, immatriculation et VIN doivent être renseignés.'};
const close=()=>{session++;urls.forEach(u=>URL.revokeObjectURL(u));urls=[];if(zoom){zoom.close();zoom.remove();zoom=null;}if(dialog){dialog.close();dialog.remove();dialog=null;}busy=false;};
const make=(tag,html='')=>{const el=document.createElement(tag);el.innerHTML=html;return el;};
function mount(row){
 close();dialog=make('dialog','<div class="hces-head"><div><small>HELIXCAR · ESPACE ADMINISTRATION</small><h2>État des lieux stockage</h2><p>'+esc(phase(row))+' · RECETTE — sans effet contractuel</p></div><button type="button" class="btn btn-outline" data-close>Fermer</button></div><div data-body>Vérification du rendez-vous…</div><p data-status role="status" aria-live="polite"></p>');
 dialog.className='hces-dialog';const requestClose=()=>{if(!busy&&(!dialog.querySelector('[data-form]')||confirm('Quitter le constat non scellé ? Les renseignements et images non envoyés seront perdus.')))close();};dialog.addEventListener('cancel',e=>{e.preventDefault();requestClose();});dialog.querySelector('[data-close]').onclick=requestClose;document.body.append(dialog);dialog.showModal();return session;
}
function body(){return dialog.querySelector('[data-body]');}
function status(s){if(dialog)dialog.querySelector('[data-status]').textContent=s;}
function carText(r){const c=r.identite_vehicule||{};return [c.modele,c.plaque,c.vin].filter(Boolean).join(' · ');}
function photoURL(b){const u=URL.createObjectURL(b);urls.push(u);return u;}
async function getBlob(p){const a=await sbAuth.storage.from(BUCKET).download(p);if(a.error||!a.data)throw Error('Photo privée momentanément indisponible.');return a.data;}
function zoomImage(u,label){if(zoom){zoom.close();zoom.remove();}zoom=make('dialog','<button class="btn btn-outline" type="button">Fermer la photo</button><img alt="'+esc(label)+'">');zoom.className='hces-zoom';zoom.querySelector('img').src=u;zoom.querySelector('button').onclick=()=>{zoom.close();zoom.remove();zoom=null;};zoom.addEventListener('cancel',()=>{zoom.remove();zoom=null;});document.body.append(zoom);zoom.showModal();}
function summary(r){const d=r.donnees||{};return [['Véhicule',carText(r)],['Phase',r.phase==='reception'?'Réception':'Restitution / livraison'],['Constat scellé (heure serveur)',new Date(r.scelle_le).toLocaleString('fr-FR',{timeZone:'Europe/Paris'})],['Kilométrage',d.km+' km'],['Clés',d.cles],['Carte grise',d.carte_grise==='non_remise'?'Non remise':d.carte_grise],['État',d.etat==='anomalies'?'Anomalies':'Aucune anomalie'],['Observations',d.observations||'—'],['Personne',d.personne],['Identité / autorisation','Vérifiée'],['Signature (recette)',d.signature_mode],['Motif',d.signature_motif||'—']];}
async function pdf(r,tick){
 if(!window.jspdf?.jsPDF)throw Error('Générateur PDF indisponible.');
 const doc=new window.jspdf.jsPDF({unit:'mm',format:'a4'});doc.setTextColor(21,51,80);doc.setFontSize(18);doc.text('HELIXCAR – CONSTAT PRIVÉ',14,18);doc.setFontSize(10);doc.text('RECETTE – sans effet contractuel – Administration uniquement',14,27);doc.text('Rapport : '+r.id,14,34);let y=43;
 for(const [k,v] of summary(r)){const lines=doc.splitTextToSize(k+' : '+v,175);if(y+lines.length*5>280){doc.addPage();y=18;}doc.text(lines,14,y);y+=lines.length*5+3;}
 // Photos scellées seulement : pas de fichiers non référencés, pas de recadrage.
 for(const [k,p] of Object.entries(r.photos||{})){const blob=await getBlob(p);if(!safe(tick))return;const u=photoURL(blob);const img=new Image();img.src=u;await img.decode();if(!safe(tick))return;doc.addPage();doc.setFontSize(12);doc.text(LABELS[k]||k,14,17);const w=Math.min(182, img.naturalWidth*250/img.naturalHeight),h=w*img.naturalHeight/img.naturalWidth;doc.addImage(img,blob.type==='image/png'?'PNG':'JPEG',14+(182-w)/2,25,w,h);}
 if(safe(tick))doc.save('EDL-stockage-RECETTE-'+r.id+'.pdf');
}
async function readOnly(r,tick,row=null){
 body().innerHTML='<div class="hces-note">Constat scellé · Aucun e-mail ni client destinataire. La remise des clés fait l’objet d’une confirmation séparée.</div><div data-passage-flow hidden></div><dl class="hces-summary">'+summary(r).map(([k,v])=>'<dt>'+esc(k)+'</dt><dd>'+esc(v)+'</dd>').join('')+'</dl><div class="hces-photos" data-gallery></div><button type="button" class="btn btn-primary" data-pdf>Télécharger le PDF privé</button>';
 body().querySelector('[data-pdf]').onclick=async()=>{if(busy)return;busy=true;try{status('Préparation du PDF…');await pdf(r,tick);if(safe(tick))status('PDF créé à partir du constat scellé.');}catch(e){if(safe(tick))status(e.message);}finally{busy=false;}};
 const flow=body().querySelector('[data-passage-flow]');
 if(row?.clientPassage&&r.scelle_le&&window.HCPassageStockageCodeV348?.mountEdlStep){
   // La suite s’affiche avant le chargement des photos, sans modifier le constat.
   window.HCPassageStockageCodeV348.mountEdlStep(flow,row,r,()=>safe(tick)&&flow.isConnected);
 }
 const gallery=body().querySelector('[data-gallery]');
 const thumbnails=Object.entries(r.photos||{}).map(([k,p])=>{const b=make('button','<span>'+esc(LABELS[k]||k)+'</span>');b.type='button';b.className='hces-photo';b.disabled=true;gallery.append(b);return {k,p,b};});
 // Les photos privées ne bloquent pas les étapes code et clés. 3 lectures en vol, dans l’ordre visuel existant.
 (async()=>{for(let i=0;i<thumbnails.length&&safe(tick);i+=3)await Promise.all(thumbnails.slice(i,i+3).map(async({k,p,b})=>{try{const blob=await getBlob(p);if(!safe(tick))return;const u=photoURL(blob),im=make('img');im.alt=LABELS[k]||k;im.src=u;b.prepend(im);b.disabled=false;b.onclick=()=>zoomImage(u,im.alt);}catch{if(safe(tick)){b.textContent=(LABELS[k]||k)+' · Indisponible';b.disabled=true;}}}));})().catch(()=>{});

}
const select=(name,labels)=>'<select name="'+name+'" required><option value="">Choisir…</option>'+Object.entries(labels).map(([k,v])=>'<option value="'+esc(k)+'">'+esc(v)+'</option>').join('')+'</select>';
async function form(row,ctx,report,tick){
 const selected=new Map(),previews=new Map(),transfers=new Map();const integrated=!!(row.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(row));
 if(!integrated){body().replaceChildren();status('Contrôle du code indisponible. Actualisez le dossier avant tout nouveau constat.');return;}
 body().innerHTML='<div class="hces-note">'+esc(carText(report))+'<br>Rendez-vous '+esc(new Date(report.horaire).toLocaleString('fr-FR',{timeZone:'Europe/Paris'}))+' · constat physique uniquement.</div><form data-form class="hces-form"><h3>Véhicule et inventaire</h3><div class="hces-grid"><label>Kilométrage *<input name="km" type="text" inputmode="numeric" pattern="[0-9]{1,7}" required></label><label>Nombre de clés *<input name="cles" type="text" inputmode="numeric" pattern="[0-9]{1,2}" required></label><label>État général *'+select('etat',{sans_anomalie:'Aucune anomalie',anomalies:'Anomalies constatées'})+'</label><label>Carte grise *'+select('carte_grise',{original:'Original remis',copie:'Copie remise',non_remise:'Non remise'})+'</label></div><label>Observations<textarea name="observations" maxlength="1600" rows="3"></textarea></label><h3>Photos du constat</h3><p>Photographiez chaque angle. Cliquez sur une image pour la voir en entier.</p><div data-slots class="hces-photos"></div><h3>Personne présente et autorisation</h3><p>Si un tiers se présente, vérifiez son prénom et son nom sur sa pièce d’identité.</p><label>Nom et prénom / raison sociale *<input name="personne" maxlength="150" required></label><label class="hces-check"><input name="autorisation_verifiee" type="checkbox" required> Personne présente et autorisation vérifiées</label><label class="hces-check"><input name="constat_physique" type="checkbox" required> Je confirme avoir réalisé ce constat physiquement.</label>'+(integrated?'<section class="hces-note" data-precheck><h3>Contrôler le code</h3><p>Demandez le code au titulaire ou à la personne autorisée avant la signature.</p><label>Code présenté (8 chiffres)<input name="precode" type="password" inputmode="numeric" pattern="[0-9]{8}" maxlength="8" autocomplete="off"></label><button type="button" class="btn btn-outline" data-verify-before>Vérifier le code</button><p data-pre-status role="status" aria-live="polite"></p></section>':'')+'<section class="hc-signature-v374" data-signature-section '+(integrated?'hidden':'')+'><style>.hces-form [data-signature-section][hidden],.hces-form [data-pad][hidden],.hces-form [data-signature-motif][hidden],.hces-form [data-exception][hidden]{display:none!important}.hc-signature-v374{display:grid;gap:8px;min-width:0}.hc-signature-v374 canvas{max-width:100%;box-sizing:border-box}.hc-signature-v374 .hc-sign-actions{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}.hc-signature-v374 .hc-sign-actions .btn{width:100%;min-height:44px;white-space:normal;justify-content:center;text-align:center}.hc-signature-v374 [data-pad-status]{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}.hc-signature-v374 [data-exception-mode][aria-pressed="true"]{border:2px solid #18549a;background:#e4effc;color:#163a5d}</style><h3>Signature du titulaire ou du tiers</h3><input type="hidden" name="signature_mode"><div data-pad><canvas width="900" height="300" aria-label="Zone de signature manuscrite" style="width:100%;height:160px;touch-action:none;border:1px solid #9db6cc;border-radius:10px;background:white;display:block"></canvas></div><div class="hc-sign-actions"><button type="button" class="btn btn-outline" data-clear-sign>Effacer la signature</button><button type="button" class="btn btn-outline" data-cannot-sign aria-pressed="false">Ne peut pas signer</button></div><small data-pad-status role="status"></small><div data-exception hidden><div class="hc-sign-actions" role="group" aria-label="Raison de la non-signature"><button type="button" class="btn btn-outline" data-exception-mode="refus" aria-pressed="false">Refus de signature</button><button type="button" class="btn btn-outline" data-exception-mode="absence" aria-pressed="false">Absence de signature</button></div><label data-signature-motif hidden>Motif<textarea name="signature_motif" maxlength="500" rows="2"></textarea></label></div></section><div class="hces-note">L’enregistrement scelle uniquement ce constat. Il ne valide ni réception des clés, ni restitution, ni fin de stockage. Aucune signature engageante dans cette recette.</div><button class="btn btn-primary" type="submit">Enregistrer l’état des lieux</button></form>';
 const f=body().querySelector('[data-form]'),grid=f.querySelector('[data-slots]');
 const values=()=>{const x=Object.fromEntries(new FormData(f).entries());return {km:x.km||'',cles:x.cles||'',etat:x.etat||'',observations:x.observations||'',carte_grise:x.carte_grise||'',personne:x.personne||'',autorisation_verifiee:f.elements.autorisation_verifiee.checked,constat_physique:f.elements.constat_physique.checked,signature_mode:x.signature_mode||'',signature_motif:x.signature_motif||''};};
 const draw=()=>{const wanted=slots(values());for(const k of [...selected.keys()])if(!wanted.includes(k)){selected.delete(k);previews.delete(k);}grid.replaceChildren();for(const k of wanted.filter(k=>k!=='signature')){const c=make('div','<strong>'+esc(LABELS[k])+' *</strong><button type="button" class="hces-image-preview" '+(previews.has(k)?'':'disabled')+'>Voir la photo</button><label class="btn btn-outline hces-file">'+(selected.has(k)?'Remplacer':'Ajouter une photo')+'<input type="file" accept="image/jpeg,image/png" capture="environment" aria-label="'+esc(LABELS[k])+'"></label><small>'+(selected.has(k)?'Photo choisie':'Photo manquante')+'</small>');c.className='hces-photo';const preview=c.querySelector('button');if(previews.has(k)){const im=make('img');im.src=previews.get(k);im.alt=LABELS[k];preview.replaceChildren(im);preview.onclick=()=>zoomImage(im.src,im.alt);}c.querySelector('input').onchange=e=>{const file=e.target.files?.[0];if(!file)return;if(!['image/jpeg','image/png'].includes(file.type)||file.size>7500000||file.size<50){status('Choisissez une image JPEG ou PNG de moins de 7,5 Mo.');return;}selected.set(k,file);previews.set(k,photoURL(file));draw();};grid.append(c);}};
 const signatureSection=f.querySelector('[data-signature-section]'),pad=f.querySelector('canvas'),padStatus=f.querySelector('[data-pad-status]'),padWrap=f.querySelector('[data-pad]'),motif=f.querySelector('[data-signature-motif]'),pen=pad.getContext('2d');
 let preValid=!integrated,preExpiry=0,ink=false,down=false,stroke=0,prevPoint=null;
 function clearPad(){stroke++;ink=false;down=false;prevPoint=null;pen.fillStyle='#fff';pen.fillRect(0,0,pad.width,pad.height);selected.delete('signature');previews.delete('signature');padStatus.textContent='';}
 const relative=e=>{const r=pad.getBoundingClientRect();return{x:(e.clientX-r.left)*pad.width/r.width,y:(e.clientY-r.top)*pad.height/r.height};};
 pad.onpointerdown=e=>{if(busy||!preValid||f.elements.signature_mode.value!=='specimen')return;down=true;prevPoint=relative(e);pad.setPointerCapture?.(e.pointerId);e.preventDefault();};
 pad.onpointermove=e=>{if(!down||busy||!preValid||!prevPoint)return;const q=relative(e);if(Math.hypot(q.x-prevPoint.x,q.y-prevPoint.y)<1)return;pen.strokeStyle='#163a5d';pen.lineCap='round';pen.lineJoin='round';pen.lineWidth=4;pen.beginPath();pen.moveTo(prevPoint.x,prevPoint.y);pen.lineTo(q.x,q.y);pen.stroke();prevPoint=q;ink=true;selected.delete('signature');e.preventDefault();};
 const endStroke=()=>{if(!down)return;down=false;prevPoint=null;if(!ink)return;const ver=++stroke;pad.toBlob(blob=>{if(!blob||!safe(tick)||!preValid||ver!==stroke||f.elements.signature_mode.value!=='specimen')return;const file=new File([blob],'signature-recette.png',{type:'image/png'});selected.set('signature',file);padStatus.textContent='Signature prête à être enregistrée.';},'image/png');};
 pad.onpointerup=endStroke;pad.onpointercancel=endStroke;f.querySelector('[data-clear-sign]').onclick=clearPad;clearPad();
 const submit=f.querySelector('button[type=submit]'),cannot=f.querySelector('[data-cannot-sign]'),exception=f.querySelector('[data-exception]'),clear=f.querySelector('[data-clear-sign]'),exceptionModes=[...f.querySelectorAll('[data-exception-mode]')];
 function signatureMode(){
  const m=f.elements.signature_mode.value, signing=m==='specimen', chosen=m==='refus'||m==='absence';
  padWrap.hidden=!signing;exception.hidden=signing;motif.hidden=!chosen;f.elements.signature_motif.required=chosen;
  clear.disabled=!signing;cannot.textContent=signing?'Ne peut pas signer':'Revenir à la signature';cannot.setAttribute('aria-pressed',String(!signing));
  exceptionModes.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.exceptionMode===m)));
  if(!signing)clearPad();else f.elements.signature_motif.value='';
  draw();
 }
 cannot.onclick=()=>{if(busy||!preValid)return;f.elements.signature_mode.value=f.elements.signature_mode.value==='specimen'?'':'specimen';f.elements.signature_motif.value='';signatureMode();};
 exceptionModes.forEach(b=>{b.onclick=()=>{if(busy||!preValid||f.elements.signature_mode.value==='specimen')return;f.elements.signature_mode.value=b.dataset.exceptionMode;f.elements.signature_motif.value='';signatureMode();};});
 f.elements.etat.onchange=draw;f.elements.carte_grise.onchange=draw;
 function setPre(valid,expiry=0){preValid=valid;preExpiry=expiry;signatureSection.hidden=!valid;submit.disabled=!valid;f.elements.signature_mode.disabled=!valid;if(valid){f.elements.signature_mode.value='specimen';f.elements.personne.readOnly=integrated;signatureMode();}else{f.elements.signature_mode.value='';f.elements.signature_motif.required=false;f.elements.personne.readOnly=false;clearPad();draw();}}
 if(integrated){
  setPre(false);const btn=f.querySelector('[data-verify-before]'),note=f.querySelector('[data-pre-status]');
  btn.onclick=async()=>{if(busy||preValid||!safe(tick))return;const d=values(),missing=slots({...d,signature_mode:''}).filter(k=>!selected.has(k));const preError=validate({...d,signature_mode:'refus',signature_motif:'précontrôle'},selected);
   if(preError||missing.length){note.textContent=preError||'Complétez les photos du constat.';return;}
   const secret=f.elements.precode.value.trim();if(!/^\d{8}$/.test(secret)){note.textContent='Saisissez les huit chiffres.';return;}
   f.elements.precode.value='';busy=true;btn.disabled=true;f.elements.personne.readOnly=true;
   try{const x=await sbAuth.rpc('hc_passage_stockage_precontroler_v374',{p_edl_id:report.id,p_client:report.client_id,p_event:report.evenement,p_code:secret,p_nom_present:d.personne,p_identite_verifiee:d.autorisation_verifiee,p_presence:d.constat_physique});
    if(!safe(tick))return;if(x.error)throw Error('Contrôle momentanément indisponible.');
    if(x.data?.code!=='PRECONTROLE_OK'){note.textContent=window.HCPassageStockageCodeV348?.messageFor?.(x.data)||({'CODE_INCORRECT':'Code incorrect.','CODE_BLOQUE':'Code bloqué.','CODE_ABSENT':'Code indisponible chez le titulaire.','IDENTITE_NE_CORRESPOND_PAS':'La personne ne correspond pas à l’autorisation.','EXPIRE_OU_MODIFIE':'Code expiré ou modifié.','PASSAGE_FUTUR':'Le rendez-vous n’a pas encore commencé.','MANDAT_REQUIS':'L’autorisation du tiers n’est plus valable.','DOSSIER_A_REVALIDER':'Le dossier ou le rendez-vous a changé. Faites-le vérifier.','FORMAT_CODE':'Saisissez les huit chiffres.','EDL_OBLIGATOIRE':'Le constat ouvert ne correspond pas à ce rendez-vous.'}[x.data?.code]||'Code non vérifié.');if(Number.isInteger(x.data?.essais_restants))note.textContent+=' '+x.data.essais_restants+' essai(s) restant(s).';return;}
    setPre(true,Date.parse(x.data.expire_le));note.textContent='✓ Code vérifié. Vous pouvez faire signer la personne présente.';f.elements.precode.disabled=true;f.elements.autorisation_verifiee.disabled=true;f.elements.constat_physique.disabled=true;
   }catch(e){if(safe(tick))note.textContent=e.message;}finally{busy=false;if(!preValid){btn.disabled=false;f.elements.personne.readOnly=false;}}
  };
 }else setPre(true);
 draw();
 f.onsubmit=async e=>{e.preventDefault();if(busy)return;if(integrated&&(!preValid||Date.now()>=preExpiry)){setPre(false);f.elements.precode.disabled=false;f.elements.autorisation_verifiee.disabled=false;f.elements.constat_physique.disabled=false;f.querySelector('[data-verify-before]').disabled=false;f.querySelector('[data-pre-status]').textContent='Le contrôle doit être renouvelé avant la signature.';status('Vérifiez le code avant la signature.');return;}const d=values(),error=validate(d,selected);if(error){status(error);return;}if(!confirm('Sceller ce constat de recette ? Les constatations et photos ne pourront plus être modifiées. Les clés ne seront pas confirmées.'))return;
 busy=true;const controls=Array.from(f.elements).filter(el=>!el.disabled);controls.forEach(el=>{el.disabled=true;});
 try{const photos={},transfer=photoTransfer(sbAuth.storage.from(BUCKET),report.id,transfers,{safe:()=>safe(tick)});for(const k of slots(d)){if(!safe(tick))return;const file=selected.get(k);status('Conservation privée : '+LABELS[k]);photos[k]=await transfer(k,file);}
 const r=await rpc('sceller',{p_id:report.id,p_donnees:d,p_photos:photos});if(!safe(tick))return;if(!['SCELLE','DEJA_SCELLE'].includes(r.code))throw Error(messages[r.code]||'Scellement refusé.');status(row.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(row)?(integrated?'État des lieux et code validés · confirmez les clés.':'État des lieux scellé · vérifiez ensuite le code et les clés.'):'État des lieux scellé · clés à confirmer séparément.');await readOnly(r.rapport,tick,row);
 }catch(e){if(safe(tick))status(e.message);}finally{busy=false;controls.forEach(el=>{el.disabled=false;});}};
}
async function open(row){
 if(_hcNavigationRole!=='admin'||!pilots.has(row.client_id))return;
 const tick=mount(row);try{const r=await rpc('lire',{p_client:row.client_id,p_event:row.id});if(!safe(tick))return;
 if(r.rapport?.scelle_le)return await readOnly(r.rapport,tick,row);
 if(r.historique?.length)return await readOnly(r.historique[0],tick);
 if(r.code!=='OK')throw Error(messages[r.code]||'État des lieux non disponible.');
 if(!row.clientPassage||!window.HCPassageStockageCodeV348?.hasAdmin?.(row))throw Error('Contrôle du code indisponible. Actualisez le dossier avant tout nouveau constat.');
 const o=await rpc('ouvrir',{p_client:row.client_id,p_event:row.id});if(!safe(tick))return;if(o.code==='DEJA_SCELLE')return await readOnly(o.rapport,tick,row);if(o.code!=='OK')throw Error(messages[o.code]||'Constat non disponible.');
 await form(row,o.contexte,o.rapport,tick);
 }catch(e){if(safe(tick)){body().replaceChildren();status(e.message);}}
}
root.HCEdlStockage={...api,load,button,open,close,canOpen};window.addEventListener('hc-session-fermee',()=>{close();pilots.clear();});
})(typeof window==='object'?window:globalThis);
