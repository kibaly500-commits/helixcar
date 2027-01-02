/* État des lieux stockage admin — candidat V153, recette explicite. Ne confirme aucune remise de clés. */
(function(root){
'use strict';
const BUCKET='edl-stockage-admin-v153';
const LABELS={avant:'Face avant',arriere:'Face arrière',gauche_avant:'Côté gauche avant',gauche_arriere:'Côté gauche arrière',droite_avant:'Côté droit avant',droite_arriere:'Côté droit arrière',habitacle:'Habitacle',coffre:'Coffre',compteur:'Compteur',vin:'Numéro de châssis',cles:'Clés',carte_grise:'Carte grise',dommage:'Dommage / anomalie',signature:'Signature spécimen'};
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
const api={LABELS,BASE,slots,validate,path,phase,esc};
if(typeof module==='object'&&module.exports){module.exports=api;return;}
let pilots=new Set(),session=0,dialog=null,zoom=null,urls=[],busy=false;
function safe(c){return c===session&&_hcNavigationRole==='admin';}
async function rpc(name,args){const v=await sbAuth.rpc('hc_edl_stockage_'+name+'_v153',args);if(v.error)throw Error('État des lieux indisponible. Actualisez le planning.');return v.data;}
async function load(){const tick=session;for(let attempt=0;attempt<2;attempt++){if(!safe(tick))return false;try{const d=await rpc('pilotes',{});if(!safe(tick))return false;if(!Array.isArray(d))throw Error('Réponse non vérifiable');pilots=new Set(d);return true;}catch{if(!safe(tick))return false;}}if(safe(tick))pilots.clear();return false;}
function canOpen(row){return _hcNavigationRole==='admin'&&pilots.has(row.client_id);}
function button(row){if(!canOpen(row))return '';const integrated=row.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(row);return '<div class="hc-prep-toolbar"><button type="button" class="btn '+(integrated?'btn-outline':'btn-primary')+'" data-planning-action="edl_stockage">'+(integrated?'État des lieux, code et clés · ':'État des lieux · ')+esc(phase(row))+'</button><small>Privé · Administration uniquement</small></div>';}
const messages={NON_CIBLE:'Ce rendez-vous n’est pas dans la recette autorisée.',RECEPTION_A_CONTROLER:'Le constat de réception de ce même véhicule doit être vérifié avant la restitution.',PASSAGE_FUTUR:'Le rendez-vous n’a pas encore commencé.',PASSAGE_HISTORIQUE:'Ce rendez-vous est historique. Aucun constat rétroactif.',DOSSIER_A_REVALIDER:'Le dossier a changé. Faites-le vérifier avant de poursuivre.',PREPARATION_A_REVALIDER:'La préparation a changé. Actualisez le dossier.',DONNEES_INCOMPLETES:'Les renseignements sont incomplets.',PHOTOS_INCOMPLETES:'Toutes les photos obligatoires sont nécessaires.',PHOTO_ABSENTE:'Une photo n’a pas été conservée.',PHOTO_INVALIDE:'Une photo ne correspond pas au constat.',BROUILLON_AUTRE_ADMIN:'Un autre administrateur a ouvert ce constat.',VEHICULE_A_PRECISER:'Modèle, immatriculation et VIN doivent être renseignés.'};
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
 const selected=new Map(),previews=new Map();
 body().innerHTML='<div class="hces-note">'+esc(carText(report))+'<br>Rendez-vous '+esc(new Date(report.horaire).toLocaleString('fr-FR',{timeZone:'Europe/Paris'}))+' · constat physique uniquement.</div><form data-form class="hces-form"><h3>Véhicule et inventaire</h3><div class="hces-grid"><label>Kilométrage *<input name="km" type="text" inputmode="numeric" pattern="[0-9]{1,7}" required></label><label>Nombre de clés *<input name="cles" type="text" inputmode="numeric" pattern="[0-9]{1,2}" required></label><label>État général *'+select('etat',{sans_anomalie:'Aucune anomalie',anomalies:'Anomalies constatées'})+'</label><label>Carte grise *'+select('carte_grise',{original:'Original remis',copie:'Copie remise',non_remise:'Non remise'})+'</label></div><label>Observations<textarea name="observations" maxlength="1600" rows="3"></textarea></label><h3>Photos du constat</h3><p>Photographiez chaque angle. Cliquez sur une image pour la voir en entier.</p><div data-slots class="hces-photos"></div><h3>Personne présente et autorisation</h3><p>Si un tiers se présente, vérifiez son prénom et son nom sur sa pièce d’identité.</p><label>Nom et prénom / raison sociale *<input name="personne" maxlength="150" required></label><label class="hces-check"><input name="autorisation_verifiee" type="checkbox" required> Personne présente et autorisation vérifiées</label><label>Signature *'+select('signature_mode',{specimen:'Signature de simulation (photo)',refus:'Refus de signature',absence:'Absence de signature'})+'</label><label>Motif de l’absence / refus<textarea name="signature_motif" maxlength="500" rows="2"></textarea></label><label class="hces-check"><input name="constat_physique" type="checkbox" required> Je confirme avoir réalisé ce constat physiquement.</label><div class="hces-note">L’enregistrement scelle uniquement ce constat. Il ne valide ni réception des clés, ni restitution, ni fin de stockage. Aucune signature engageante dans cette recette.</div><button class="btn btn-primary" type="submit">Sceller le constat privé</button></form>';
 const f=body().querySelector('[data-form]'),grid=f.querySelector('[data-slots]');
 const values=()=>{const x=Object.fromEntries(new FormData(f).entries());return {km:x.km||'',cles:x.cles||'',etat:x.etat||'',observations:x.observations||'',carte_grise:x.carte_grise||'',personne:x.personne||'',autorisation_verifiee:f.elements.autorisation_verifiee.checked,constat_physique:f.elements.constat_physique.checked,signature_mode:x.signature_mode||'',signature_motif:x.signature_motif||''};};
 const draw=()=>{const wanted=slots(values());for(const k of [...selected.keys()])if(!wanted.includes(k)){selected.delete(k);previews.delete(k);}grid.replaceChildren();for(const k of wanted){const c=make('div','<strong>'+esc(LABELS[k])+' *</strong><button type="button" class="hces-image-preview" '+(previews.has(k)?'':'disabled')+'>Voir la photo</button><label class="btn btn-outline hces-file">'+(selected.has(k)?'Remplacer':'Ajouter une photo')+'<input type="file" accept="image/jpeg,image/png" capture="environment" aria-label="'+esc(LABELS[k])+'"></label><small>'+(selected.has(k)?'Photo choisie':'Photo manquante')+'</small>');c.className='hces-photo';const preview=c.querySelector('button');if(previews.has(k)){const im=make('img');im.src=previews.get(k);im.alt=LABELS[k];preview.replaceChildren(im);preview.onclick=()=>zoomImage(im.src,im.alt);}c.querySelector('input').onchange=e=>{const file=e.target.files?.[0];if(!file)return;if(!['image/jpeg','image/png'].includes(file.type)||file.size>7500000||file.size<50){status('Choisissez une image JPEG ou PNG de moins de 7,5 Mo.');return;}selected.set(k,file);previews.set(k,photoURL(file));draw();};grid.append(c);}};
 f.elements.etat.onchange=draw;f.elements.carte_grise.onchange=draw;f.elements.signature_mode.onchange=draw;draw();
 f.onsubmit=async e=>{e.preventDefault();if(busy)return;const d=values(),error=validate(d,selected);if(error){status(error);return;}if(!confirm('Sceller ce constat de recette ? Les constatations et photos ne pourront plus être modifiées. Les clés ne seront pas confirmées.'))return;
 busy=true;const controls=Array.from(f.elements).filter(el=>!el.disabled);controls.forEach(el=>{el.disabled=true;});
 try{const photos={};for(const k of slots(d)){if(!safe(tick))return;const file=selected.get(k),p=path(report.id,k,crypto.randomUUID(),file.type==='image/png'?'png':'jpg');status('Conservation privée : '+LABELS[k]);const u=await sbAuth.storage.from(BUCKET).upload(p,file,{contentType:file.type,upsert:false});if(u.error)throw Error('Enregistrement de la photo impossible. Réessayez sans quitter le constat.');photos[k]=p;}
 const r=await rpc('sceller',{p_id:report.id,p_donnees:d,p_photos:photos});if(!safe(tick))return;if(!['SCELLE','DEJA_SCELLE'].includes(r.code))throw Error(messages[r.code]||'Scellement refusé.');status(row.clientPassage&&window.HCPassageStockageCodeV348?.hasAdmin?.(row)?'État des lieux scellé · vérifiez ensuite le code et les clés.':'État des lieux scellé · clés à confirmer séparément.');await readOnly(r.rapport,tick,row);
 }catch(e){if(safe(tick))status(e.message);}finally{busy=false;controls.forEach(el=>{el.disabled=false;});}};
}
async function open(row){
 if(_hcNavigationRole!=='admin'||!pilots.has(row.client_id))return;
 const tick=mount(row);try{const r=await rpc('lire',{p_client:row.client_id,p_event:row.id});if(!safe(tick))return;
 if(r.rapport?.scelle_le)return await readOnly(r.rapport,tick,row);
 if(r.historique?.length)return await readOnly(r.historique[0],tick);
 if(r.code!=='OK')throw Error(messages[r.code]||'État des lieux non disponible.');
 const o=await rpc('ouvrir',{p_client:row.client_id,p_event:row.id});if(!safe(tick))return;if(o.code==='DEJA_SCELLE')return await readOnly(o.rapport,tick,row);if(o.code!=='OK')throw Error(messages[o.code]||'Constat non disponible.');
 await form(row,o.contexte,o.rapport,tick);
 }catch(e){if(safe(tick)){body().replaceChildren();status(e.message);}}
}
root.HCEdlStockage={...api,load,button,open,close,canOpen};window.addEventListener('hc-session-fermee',()=>{close();pilots.clear();});
})(typeof window==='object'?window:globalThis);
