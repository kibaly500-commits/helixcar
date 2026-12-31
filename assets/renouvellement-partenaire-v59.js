/* Renouvellement annuel V59 : recette, sans envoi externe. */
(function(){
'use strict';
const BUCKET='renouvellements-partenaires-v59';
const ETATS={a_transmettre:'À transmettre',en_examen:'Transmis · en cours d’examen',valide:'Validé',a_corriger:'À corriger'};
const EXT={'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png'};
const ERR={NON_AUTORISE:'Accès indisponible.',DATE_INVALIDE:'Vérifiez la date du document.',DOCUMENT_INVALIDE:'Le fichier n’a pas pu être enregistré.',DOCUMENT_REQUIS:'Un justificatif est obligatoire.',RNE_RECENT_REQUIS:'Transmettez un justificatif RNE/Kbis de moins de 3 mois.',ADCS_RECENTE_REQUISE:'Transmettez une ADCS récente, délivrée à partir du 1er décembre de cette campagne.',DEJA_EN_EXAMEN:'Ce justificatif est déjà en cours d’examen.',PIECE_NON_EXAMINABLE:'Actualisez le dossier, cette pièce a déjà été traitée.'};
const n=(tag,text,cls)=>{const a=document.createElement(tag);if(text!=null)a.textContent=text;if(cls)a.className=cls;return a;};
const btn=(text,action,cls='btn btn-sm btn-outline')=>{let b=n('button',text,cls);b.type='button';b.onclick=action;return b;};
function dateFr(iso){if(!iso)return '';const [a,m,j]=String(iso).slice(0,10).split('-');return [j,m,a].join('/');}
async function rpc(fn,args={}){const r=await sbAuth.rpc(fn,args);if(r.error||!r.data?.ok)throw Error(ERR[r.data?.code]||'Service temporairement indisponible. Réessayez.');return r.data;}
function statusLabel(s){return n('small',ETATS[s]||'À transmettre',s==='valide'?'hc-dossier-ok':s==='en_examen'?'hc-dossier-muted':'hc-dossier-attendu');}
function instructionADCS(){
 let d=n('details'),s=n('summary','Comment obtenir mon attestation ?'),ol=n('ol');
 for(const t of ['Ouvrez le service officiel Mes points permis.','Identifiez-vous avec FranceConnect.','Téléchargez uniquement l’Attestation de droits à conduire sécurisée (ADCS) au format PDF.','Revenez ici : indiquez sa date de délivrance et déposez le PDF.'])ol.append(n('li',t));
 let a=n('a','Ouvrir la démarche officielle →');a.href='https://www.service-public.gouv.fr/particuliers/vosdroits/R17121';a.target='_blank';a.rel='noopener noreferrer';
 d.append(s,ol,n('p','Ne transmettez ni capture du nombre de points ni relevé d’information intégral.'),a);return d;
}
function panneau(parent,id){let p=parent.querySelector('#'+id);if(!p){p=n('section',null,'card hc-dossier-partenaire');p.id=id;parent.append(p);}return p;}
function titre(p,d){
 p.replaceChildren(n('h3','Renouvellement annuel · '+d.annee));
 p.append(n('p','À compléter chaque décembre, avant le 31/12/'+d.annee+'. Les documents d’inscription restent conservés.','hc-dossier-muted'));
 if(d.manquant>0)p.append(n('p',d.manquant+' élément(s) à transmettre ou corriger. '+(d.retard?'Les nouvelles missions concernées sont réservées aux dossiers à jour. Vos missions existantes restent accessibles.':'Cette campagne ne bloque pas les nouvelles missions avant son échéance, sauf dossier déjà en défaut.'),'hc-dossier-attendu'));
 if(d.a_examiner>0)p.append(n('p',d.a_examiner+' élément(s) en cours d’examen par HelixCar.','hc-dossier-muted'));
 if(!d.manquant&&!d.a_examiner)p.append(n('p','Votre renouvellement annuel est validé.','hc-dossier-ok'));
}
async function fichierValide(f){if(!f||!EXT[f.type]||!f.size||f.size>10485760)throw Error('Choisissez un PDF, JPG ou PNG de 10 Mo maximum.');const a=new Uint8Array(await f.slice(0,8).arrayBuffer());if(!(f.type==='application/pdf'?String.fromCharCode(...a.slice(0,5))==='%PDF-':f.type==='image/jpeg'?a[0]===255&&a[1]===216&&a[2]===255:a[0]===137&&a[1]===80&&a[2]===78&&a[3]===71))throw Error('Le contenu du fichier ne correspond pas au format annoncé.');}
async function consulter(chemin){
 let w=window.open('','_blank');try{let r=await sbAuth.storage.from(BUCKET).createSignedUrl(chemin,120);if(r.error||!r.data?.signedUrl||!w)throw Error();w.opener=null;w.location=r.data.signedUrl;}catch(e){if(w)w.close();alert('Impossible de consulter ce justificatif.');}
}
async function partner(parent,session,valid){
 const p=panneau(parent,'hc-renouvellement-partenaire-v59');p.hidden=true;
 try{
  const d=await rpc('hc_renouvellement_v59');if(!valid()||!p.isConnected)return;if(!d.active)return;
  p.hidden=false;titre(p,d);
  for(const item of d.pieces||[]){
   let row=n('div',null,'hc-dossier-piece'),head=n('div',null,'hc-dossier-piece-head'),actions=n('div',null,'hc-dossier-piece-actions'),msg=n('p',null,'hc-dossier-muted');msg.setAttribute('role','status');
   head.append(n('strong',item.libelle),statusLabel(item.etat));row.append(head);
   if(item.code==='adcs')row.append(instructionADCS());
   if(item.motivation)row.append(n('p','Motif : '+item.motivation,'hc-dossier-attendu'));
   if(item.chemin)actions.append(btn('Consulter',()=>consulter(item.chemin)));
   if(item.etat==='a_transmettre'||item.etat==='a_corriger'){
    const upload=async(f,date)=>{
     if(!valid()||msg.dataset.busy)return;msg.dataset.busy='1';for(const b of actions.querySelectorAll('button,input'))b.disabled=true;msg.textContent='Enregistrement…';
     try{
      let chemin=null;
      if(f){await fichierValide(f);if(!valid())return;chemin=session.id+'/'+d.annee+'/'+item.code+'-'+crypto.randomUUID()+'.'+EXT[f.type];const s=await sbAuth.auth.getSession();if(!valid()||s.data?.session?.user?.id!==session.uid)throw Error('Session expirée.');const u=await sbAuth.storage.from(BUCKET).upload(chemin,f,{contentType:f.type,upsert:false});if(u.error)throw Error('Impossible de déposer ce fichier.');}
      if(!valid())return;await rpc('hc_renouvellement_transmettre_v59',{p_code:item.code,p_chemin:chemin,p_date_document:date||null});
      if(valid())await partner(parent,session,valid);
     }catch(e){if(valid())msg.textContent=e.message;}finally{delete msg.dataset.busy;for(const b of actions.querySelectorAll('button,input'))b.disabled=false;}
    };
    if(item.modalite==='confirmation'||item.modalite==='confirmation_ou_document'){
      let confirmation=n('label'),check=n('input');check.type='checkbox';
      confirmation.append(check,n('span',item.modalite==='confirmation'?' J’ai vérifié ces données et les ai actualisées si nécessaire.':' Le document déjà enregistré reste valide et inchangé.'));
      let confirmer=btn('Confirmer',()=>{if(check.checked)upload(null,null);else msg.textContent='Veuillez confirmer après avoir vérifié.';});
      actions.append(confirmation,confirmer);
    }
    if(item.modalite!=='confirmation'){
      let f=n('input');f.type='file';f.accept='application/pdf,image/jpeg,image/png';f.setAttribute('aria-label','Justificatif '+item.libelle);
      let date=null;
      if(item.code==='adcs'||item.code==='kbis'){let l=n('label','Date de délivrance du document ');date=n('input');date.type='date';date.required=true;date.setAttribute('aria-label','Date de délivrance '+item.libelle);l.append(date);actions.append(l);}
      actions.append(f,btn('Transmettre le justificatif',()=>{if(!f.files?.[0]){msg.textContent='Choisissez un fichier.';return;}if(date&&!date.value){msg.textContent='Indiquez sa date de délivrance.';return;}upload(f.files[0],date?.value);},'btn btn-primary btn-sm'));
    }
   }
   row.append(actions,msg);p.append(row);
  }
 }catch(e){if(valid()&&p.isConnected){p.hidden=true;/* Ne masquer ou modifier aucune fonction du dossier existant. */}}
}
async function notice(parent,valid,open){
 let p=parent.querySelector('#hc-renouvellement-notice-v59');if(!p){p=n('div',null,'hc-dossier-alerte');p.id='hc-renouvellement-notice-v59';parent.prepend(p);}p.hidden=true;
 try{const d=await rpc('hc_renouvellement_v59');if(!valid()||!p.isConnected||!d.active||!d.manquant)return;p.hidden=false;p.replaceChildren(n('strong','Renouvellement annuel · '+d.annee),n('p',d.manquant+' élément(s) '+(d.retard?'à régulariser.':'à compléter avant le 31 décembre.')));p.append(btn('Mettre à jour mon dossier',open,'btn btn-primary btn-sm'));}catch(e){}
}
async function admin(parent,id,valid){
 let p=panneau(parent,'hc-renouvellement-admin-v59');p.hidden=true;
 try{const d=await rpc('hc_renouvellement_v59',{p_partenaire:id});if(!valid()||!p.isConnected||!d.active)return;p.hidden=false;titre(p,d);
 for(const item of d.pieces||[]){
  let row=n('div',null,'hc-dossier-piece'),actions=n('div',null,'hc-dossier-piece-actions'),msg=n('p',null,'hc-dossier-muted');msg.setAttribute('role','status');
  row.append(n('strong',item.libelle),statusLabel(item.etat));
  if(item.transmis_le)row.append(n('p','Transmis le '+dateFr(item.transmis_le)+(item.date_document?' · document du '+dateFr(item.date_document):''),'hc-dossier-muted'));
  if(item.chemin)actions.append(btn('Consulter',()=>consulter(item.chemin)));
  else if(item.id)row.append(n('p','Confirmation du partenaire, sans nouvelle pièce.','hc-dossier-muted'));
  if(item.motivation)row.append(n('p','Motif : '+item.motivation));
  if(item.etat==='en_examen'){
   let motif=n('input');motif.type='text';motif.maxLength=500;motif.placeholder='Motif si correction nécessaire';motif.setAttribute('aria-label','Motif de correction '+item.libelle);
   let dec=async(v)=>{if(!valid()||msg.dataset.busy)return;if(v==='a_corriger'&&motif.value.trim().length<3){msg.textContent='Indiquez la correction attendue.';return;}msg.dataset.busy='1';for(const b of actions.querySelectorAll('button,input'))b.disabled=true;try{await rpc('hc_renouvellement_decision_v59',{p_partenaire:id,p_piece:item.id,p_decision:v,p_motif:v==='a_corriger'?motif.value.trim():null});if(valid())await admin(parent,id,valid);}catch(e){msg.textContent=e.message;}finally{delete msg.dataset.busy;for(const b of actions.querySelectorAll('button,input'))b.disabled=false;}};
   actions.append(btn('Valider',()=>dec('valide'),'btn btn-primary btn-sm'),motif,btn('Demander une correction',()=>dec('a_corriger')));
  }
  row.append(actions,msg);p.append(row);
 }
 }catch(e){p.hidden=true;}
}
window.HCRenouvellementV59={partner,notice,admin};
})();
