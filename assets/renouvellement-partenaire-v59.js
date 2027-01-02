/* Renouvellement annuel V59 : recette, sans envoi externe. */
(function(){
'use strict';
const BUCKET='renouvellements-partenaires-v59';
let scrollRenouvellement=false;
const ETATS={a_transmettre:'À transmettre',en_examen:'Transmis · en cours d’examen',valide:'Validé',a_corriger:'À corriger'};
const EXT={'application/pdf':'pdf','image/jpeg':'jpg','image/png':'png'};
const ERR={NON_AUTORISE:'Accès indisponible.',DATE_INVALIDE:'Vérifiez la date du document.',DOCUMENT_INVALIDE:'Le fichier n’a pas pu être enregistré.',DOCUMENT_REQUIS:'Un justificatif est obligatoire.',RNE_RECENT_REQUIS:'Transmettez un justificatif RNE/Kbis de moins de 3 mois.',ADCS_RECENTE_REQUISE:'Transmettez une ADCS récente, délivrée à partir du 1er décembre de cette campagne.',DEJA_EN_EXAMEN:'Ce justificatif est déjà en cours d’examen.',PIECE_NON_EXAMINABLE:'Actualisez le dossier, cette pièce a déjà été traitée.'};
const n=(tag,text,cls)=>{const a=document.createElement(tag);if(text!=null)a.textContent=text;if(cls)a.className=cls;return a;};
const btn=(text,action,cls='btn btn-sm btn-outline')=>{let b=n('button',text,cls);b.type='button';b.onclick=action;if(cls.split(' ').includes('rn-primary')){b.style.setProperty('background','#285b97','important');b.style.setProperty('background-image','none','important');b.style.setProperty('border-color','#285b97','important');b.style.setProperty('color','#fff','important');}return b;};
function dateFr(iso){if(!iso)return '';const [a,m,j]=String(iso).slice(0,10).split('-');return [j,m,a].join('/');}
async function rpc(fn,args={}){const r=await sbAuth.rpc(fn,args);if(r.error||!r.data?.ok)throw Error(ERR[r.data?.code]||'Service temporairement indisponible. Réessayez.');return r.data;}
function statusLabel(s,code){const texte=s==='valide'&&code==='adcs'?'Validé pour la campagne':ETATS[s]||'À transmettre';return n('small',texte,'rn-status rn-'+(s||'a_transmettre'));}
function instructionADCS(){
 let d=n('details',null,'rn-guide'),s=n('summary','Comment obtenir mon attestation ?'),ol=n('ol');
 for(const t of ['Ouvrez le service officiel Mes points permis.','Identifiez-vous avec FranceConnect.','Téléchargez uniquement l’Attestation de droits à conduire sécurisée (ADCS) au format PDF.','Revenez ici : indiquez sa date de délivrance et déposez le PDF.'])ol.append(n('li',t));
 let a=n('a','Ouvrir la démarche officielle →','rn-guide-link');a.href='https://www.service-public.gouv.fr/particuliers/vosdroits/R17121';a.target='_blank';a.rel='noopener noreferrer';
 d.append(s,ol,n('p','Ne transmettez ni capture du nombre de points ni relevé d’information intégral.'),a);return d;
}
function panneau(parent,id){let p=parent.querySelector('#'+id);if(!p){p=n('section',null,'card hc-dossier-partenaire');p.id=id;parent.append(p);}return p;}
function titre(p,d){
 const exercice=Number(d.annee)+1;
 const total=(d.pieces||[]).length, valides=(d.pieces||[]).filter(x=>x.etat==='valide').length;
 const hero=n('div',null,'rn-hero');hero.append(n('div','DOSSIER PROFESSIONNEL','rn-kicker'),n('h3','Renouvellement annuel · '+exercice));
 hero.append(n('p','Préparez vos missions de '+exercice+' : transmettez vos justificatifs du 1er au 31 décembre '+d.annee+' inclus. Vos documents d’inscription restent conservés.','rn-description'));
 const stats=n('div',null,'rn-stats');
 for(const [chiffre,texte] of [[valides,'Validés'],[d.a_examiner,'En cours d’examen'],[d.manquant,'À transmettre']]){const cell=n('div',null,'rn-stat');cell.append(n('strong',String(chiffre)),n('span',texte));stats.append(cell);}
 hero.append(stats);
 const barre=n('progress');barre.max=total||1;barre.value=valides;barre.setAttribute('aria-label',valides+' documents validés sur '+total);hero.append(barre);
 if(d.manquant>0)hero.append(n('p',d.retard?'Les nouvelles missions concernées sont réservées aux dossiers à jour. Vos missions existantes restent accessibles.':'Sans dossier à jour au 1er janvier '+exercice+', vous ne pourrez plus accepter de nouvelles missions concernées jusqu’à régularisation. Les justificatifs en cours d’examen ne bloquent pas votre accès.','rn-note'));
 if(!d.manquant&&!d.a_examiner)hero.append(n('p','Votre renouvellement annuel est validé.','rn-note'));
 p.replaceChildren(hero);
 const grid=n('div',null,'rn-grid');p.append(grid);return grid;
}
async function fichierValide(f){if(!f||!EXT[f.type]||!f.size||f.size>10485760)throw Error('Choisissez un PDF, JPG ou PNG de 10 Mo maximum.');const a=new Uint8Array(await f.slice(0,8).arrayBuffer());if(!(f.type==='application/pdf'?String.fromCharCode(...a.slice(0,5))==='%PDF-':f.type==='image/jpeg'?a[0]===255&&a[1]===216&&a[2]===255:a[0]===137&&a[1]===80&&a[2]===78&&a[3]===71))throw Error('Le contenu du fichier ne correspond pas au format annoncé.');}
async function consulter(chemin){
 let w=window.open('','_blank');try{let r=await sbAuth.storage.from(BUCKET).createSignedUrl(chemin,120);if(r.error||!r.data?.signedUrl||!w)throw Error();w.opener=null;w.location=r.data.signedUrl;}catch(e){if(w)w.close();alert('Impossible de consulter ce justificatif.');}
}
async function partner(parent,session,valid){
 const p=panneau(parent,'hc-renouvellement-partenaire-v59');p.hidden=true;
 try{
  const d=await rpc('hc_renouvellement_v59');if(!valid()||!p.isConnected)return;if(!d.active)return;
  p.hidden=false;const grid=titre(p,d);
  for(const item of d.pieces||[]){
   let row=n('section',null,'hc-dossier-piece rn-doc'),head=n('div',null,'hc-dossier-piece-head rn-head'),actions=n('div',null,'hc-dossier-piece-actions rn-actions'),msg=n('p',null,'rn-message');msg.setAttribute('role','status');
   row.dataset.code=item.code;head.append(n('strong',item.libelle),statusLabel(item.etat,item.code));row.append(head);if(item.code==='adcs')row.classList.add('rn-adcs');
   if(item.code==='adcs'){row.append(instructionADCS());if(item.date_document)row.append(n('p','Émise le '+dateFr(item.date_document)+' · Validité : 4 mois à compter de son émission.','rn-date'));}
   if(item.code==='kbis'&&item.etat==='a_transmettre'){row.append(n('p','Justificatif délivré il y a 3 mois maximum.','rn-date'));const a=n('a','Obtenir gratuitement un extrait RNE →','rn-guide-link');a.href='https://entreprendre.service-public.gouv.fr/vosdroits/R19859';a.target='_blank';a.rel='noopener noreferrer';row.append(a);}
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
      const bloc=n('div',null,'rn-confirm');
      let confirmation=n('label',null,'rn-check'),check=n('input');check.type='checkbox';
      confirmation.append(check,n('span',item.modalite==='confirmation'?' J’ai vérifié ces données et les ai actualisées si nécessaire.':item.code==='rcpro'?' Mon attestation RC Pro couvre toujours mon activité et reste valable au 1er janvier '+(Number(d.annee)+1)+'.':' Le document déjà enregistré reste valide et inchangé.'));
      let confirmer=btn('Confirmer',()=>{if(check.checked)upload(null,null);else msg.textContent='Veuillez confirmer après avoir vérifié.';},'btn btn-primary btn-sm rn-primary');
      bloc.append(confirmation,confirmer);actions.append(bloc);
    }
    if(item.modalite!=='confirmation'){
      const form=n('div',null,'rn-upload');
      let f=n('input');f.type='file';f.accept=item.code==='adcs'?'application/pdf':'application/pdf,image/jpeg,image/png';f.setAttribute('aria-label','Justificatif '+item.libelle);f.hidden=true;
      let date=null;
      if(item.code==='adcs'||item.code==='kbis'){let l=n('label',null,'rn-field');l.append(n('span','Date de délivrance du document'));date=n('input');date.type='date';date.required=true;date.setAttribute('aria-label','Date de délivrance '+item.libelle);l.append(date);form.append(l);}
      const zone=n('div',null,'rn-filebox'),nom=n('span','Aucun fichier sélectionné','rn-filename'),format=n('span',item.code==='adcs'?'PDF · 10 Mo max.':'PDF, JPG ou PNG · 10 Mo max.','rn-format');
      const choisir=btn('Choisir un fichier',()=>f.click(),'btn btn-sm btn-outline rn-secondary');choisir.setAttribute('aria-label','Choisir un fichier : '+item.libelle);
      f.onchange=()=>{nom.textContent=f.files?.[0]?.name||'Aucun fichier sélectionné';};
      zone.append(choisir,nom,format,f);form.append(zone);
      form.append(btn('Transmettre le justificatif',()=>{if(!f.files?.[0]){msg.textContent='Choisissez un fichier.';return;}if(item.code==='adcs'&&f.files[0].type!=='application/pdf'){msg.textContent='Choisissez le PDF officiel de votre ADCS.';return;}if(date&&!date.value){msg.textContent='Indiquez sa date de délivrance.';return;}upload(f.files[0],date?.value);},'btn btn-primary btn-sm rn-primary'));
      if(item.modalite==='confirmation_ou_document'){
        const details=n('details',null,'rn-replace'),summary=n('summary',item.code==='rcpro'?'Mon attestation a changé':'Mon document a changé');details.append(summary,form);actions.append(details);
      }else actions.append(form);
    }
   }
   row.append(actions,msg);grid.append(row);
  }
  if(scrollRenouvellement){scrollRenouvellement=false;p.scrollIntoView({block:'start',behavior:'smooth'});}
 }catch(e){if(valid()&&p.isConnected){p.hidden=true;/* Ne masquer ou modifier aucune fonction du dossier existant. */}}
}
async function notice(parent,valid,open){
 let p=parent.querySelector('#hc-renouvellement-notice-v59');if(!p){p=n('div',null,'hc-dossier-alerte');p.id='hc-renouvellement-notice-v59';parent.prepend(p);}p.hidden=true;
 try{const d=await rpc('hc_renouvellement_v59');if(!valid()||!p.isConnected||!d.active||!d.manquant)return;p.hidden=false;p.replaceChildren(n('strong','Renouvellement annuel · '+(Number(d.annee)+1)),n('p',d.manquant+' élément(s) '+(d.retard?'à régulariser.':'à compléter au plus tard le 31 décembre.')));p.append(btn('Mettre à jour mon dossier',()=>{scrollRenouvellement=true;open();},'btn btn-primary btn-sm rn-primary'));}catch(e){}
}
async function admin(parent,id,valid){
 let p=panneau(parent,'hc-renouvellement-admin-v59');p.hidden=true;
 try{const d=await rpc('hc_renouvellement_v59',{p_partenaire:id});if(!valid()||!p.isConnected||!d.active)return;p.hidden=false;const grid=titre(p,d);
 for(const item of d.pieces||[]){
  let row=n('section',null,'hc-dossier-piece rn-doc'),actions=n('div',null,'hc-dossier-piece-actions rn-actions'),msg=n('p',null,'rn-message');msg.setAttribute('role','status');
  const head=n('div',null,'hc-dossier-piece-head rn-head');row.dataset.code=item.code;head.append(n('strong',item.libelle),statusLabel(item.etat,item.code));row.append(head);
  if(item.transmis_le)row.append(n('p','Transmis le '+dateFr(item.transmis_le)+(item.date_document?' · document du '+dateFr(item.date_document):''),'rn-date'));
  if(item.code==='adcs'&&item.date_document)row.append(n('p','Vérifiez la date d’émission sur le PDF. Validité : 4 mois à compter de son émission.','rn-date'));
  if(item.chemin)actions.append(btn('Consulter',()=>consulter(item.chemin)));
  else if(item.id)row.append(n('p',item.code==='rcpro'?'Le partenaire confirme que son assurance couvre toujours son activité et le 1er janvier '+(Number(d.annee)+1)+'. Vérifiez l’attestation existante.':'Confirmation du partenaire, sans nouvelle pièce.','rn-date'));
  if(item.motivation)row.append(n('p','Motif : '+item.motivation));
  if(item.etat==='en_examen'){
   let motif=n('input');motif.type='text';motif.maxLength=500;motif.placeholder='Motif si correction nécessaire';motif.setAttribute('aria-label','Motif de correction '+item.libelle);
   let dec=async(v)=>{if(!valid()||msg.dataset.busy)return;if(v==='a_corriger'&&motif.value.trim().length<3){msg.textContent='Indiquez la correction attendue.';return;}msg.dataset.busy='1';for(const b of actions.querySelectorAll('button,input'))b.disabled=true;try{await rpc('hc_renouvellement_decision_v59',{p_partenaire:id,p_piece:item.id,p_decision:v,p_motif:v==='a_corriger'?motif.value.trim():null});if(valid())await admin(parent,id,valid);}catch(e){msg.textContent=e.message;}finally{delete msg.dataset.busy;for(const b of actions.querySelectorAll('button,input'))b.disabled=false;}};
   const decision=n('div',null,'rn-admin-decision');decision.append(btn('Valider',()=>dec('valide'),'btn btn-primary btn-sm rn-primary'),motif,btn('Demander une correction',()=>dec('a_corriger'),'btn btn-sm btn-outline rn-secondary'));actions.append(decision);
  }
  row.append(actions,msg);grid.append(row);
 }
 }catch(e){p.hidden=true;}
}
window.HCRenouvellementV59={partner,notice,admin};
})();
