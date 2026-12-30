(() => {
'use strict';
const $=id=>document.getElementById(id), node=(tag,text,cls)=>{const e=document.createElement(tag);if(text!=null)e.textContent=text;if(cls)e.className=cls;return e}, btn=(label,action,cls='btn btn-outline')=>{const b=node('button',label,cls);b.type='button';b.addEventListener('click',action);return b};
const date=t=>t?new Date(t).toLocaleDateString('fr-FR',{timeZone:'Europe/Paris'}):'—';
const lib=m=>m?(CONV_LIB_METIER[m]||m):'Tous les partenaires actifs';
const audience=a=>a.partenaire_cible?(a.partenaire_nom||'Partenaire sélectionné'):lib(a.metier);
async function rpc(name,args={}){const {data,error}=await sbAuth.rpc(name,args);if(error)throw Error(error.message||'Service indisponible');return data;}
let epoch=0, key='', openId=null, annonces=[], dlg=null, seenSession=new Set(), writing=false, adminAction=null, adminDlg=null, adminLoading=null, adminEditing=false, adminRequest=0, adminSignature=null, activeRole=null, activeAuthUid=null;
function reset(){epoch++;activeRole=null;activeAuthUid=null;adminLoading=null;adminEditing=false;adminRequest++;adminSignature=null;adminAction=null;if(adminDlg?.open)adminDlg.close();if(adminDlg)adminDlg.replaceChildren();key='';seenSession.clear();annonces=[];openId=null;writing=false;if(dlg?.open)dlg.close();if(dlg)dlg.replaceChildren();if($('hc-com-admin'))$('hc-com-admin').replaceChildren();if($('hc-com-partenaire'))$('hc-com-partenaire').replaceChildren();}
function valid(g,r){return epoch===g&&currentRole===r;}
function note(el,text){el.textContent=text;}
function status(a){return a.valide_at?'Prise de connaissance confirmée':a.recu_at?'Affichée · confirmation attendue':'En attente de réception';}
function setSeen(id){seenSession.add(id);if(key){try{sessionStorage.setItem(key+':'+id,'1')}catch(_){}}}
function seen(id){if(seenSession.has(id))return true;try{return !!key&&sessionStorage.getItem(key+':'+id)==='1'}catch(_){return false}}
async function start(role){const authUid=window._dernierAuthUserTraite||null;if(role==='admin'&&activeRole==='admin'&&authUid&&authUid===activeAuthUid)return;reset();activeRole=role;activeAuthUid=authUid;if(role!=='convoyeur')return;const g=epoch;try{const session=(await sbAuth.auth.getSession()).data.session;if(!valid(g,'convoyeur')||!session?.user?.id)return;let sid='';try{const p=session.access_token.split('.')[1];sid=JSON.parse(atob(p.replace(/-/g,'+').replace(/_/g,'/'))).session_id||''}catch(_){};key=sid?'hc-communication:'+session.user.id+':'+sid:'';await loadPartner(true,g);}catch(_){} }
async function loadPartner(auto=false,g=epoch){const host=$('hc-com-partenaire');if(!valid(g,'convoyeur'))return;try{const result=await rpc('hc_communications_mes_annonces');if(!valid(g,'convoyeur'))return;annonces=result||[];renderPartner();if(auto&&!dlg?.open)nextPending();}catch(e){if(valid(g,'convoyeur')&&host)host.replaceChildren(node('p','Newsletters temporairement indisponibles. Vous pouvez continuer votre activité.'));}}
function nextPending(){const a=annonces.find(x=>!x.valide_at&&!seen(x.id));if(a)openAnnouncement(a);}
function renderPartner(){const host=$('hc-com-partenaire');if(!host||currentRole!=='convoyeur')return;host.replaceChildren();if(!annonces.length){host.append(node('p','Aucune newsletter reçue pour le moment'));return;}for(const a of annonces){const row=node('article',null,'hc-com-card');row.append(node('h3',a.titre),node('p',date(a.publie_at)+' · '+status(a),'hc-com-meta'),btn('Consulter',()=>openAnnouncement(a)));host.append(row)}}
function dialog(){if(dlg)return dlg;dlg=node('dialog',null,'hc-com-dialog');dlg.setAttribute('aria-labelledby','hc-com-titre');dlg.addEventListener('cancel',e=>{e.preventDefault();dismiss()});document.body.append(dlg);return dlg;}
function dismiss(){if(writing)return;const d=dialog();if(d.open)d.close();openId=null;}
async function openAnnouncement(a){if(currentRole!=='convoyeur'||dlg?.open)return;const g=epoch;openId=a.id;const d=dialog(),head=node('header'),title=node('h2',a.titre),close=btn('×',dismiss,'hc-com-close');title.id='hc-com-titre';close.setAttribute('aria-label','Fermer temporairement');head.append(title,close);const body=node('p',a.contenu,'hc-com-texte');const info=node('p',a.valide_at?'Vous avez déjà pris connaissance de cette newsletter.':'Vous pourrez retrouver cette newsletter dans votre espace Newsletters.','hc-com-meta');const ack=btn(a.valide_at?'Fermer':'J’ai pris connaissance',async()=>{if(a.valide_at){dismiss();return}if(writing)return;writing=true;ack.disabled=true;close.disabled=true;try{const result=await rpc('hc_communication_reception',{p_id:a.id,p_valider:true});if(!valid(g,'convoyeur')||openId!==a.id)return;Object.assign(a,result?.[0]||{});for(const x of annonces)if(x.id===a.id)Object.assign(x,result?.[0]||{});writing=false;dismiss();renderPartner();nextPending();}catch(e){if(valid(g,'convoyeur')){note(info,'Confirmation impossible. Réessayez ou fermez temporairement.');ack.disabled=false;close.disabled=false;writing=false;}}},'btn btn-primary');d.replaceChildren(head,node('p','Newsletter HelixCar · '+date(a.publie_at),'hc-com-meta'),body,info,ack);d.showModal();setSeen(a.id);try{const result=await rpc('hc_communication_reception',{p_id:a.id,p_valider:false});if(valid(g,'convoyeur')&&openId===a.id){const first=result?.[0];if(first?.recu_at)a.recu_at=first.recu_at;if(first?.valide_at)a.valide_at=first.valide_at;for(const x of annonces)if(x.id===a.id){if(first?.recu_at)x.recu_at=first.recu_at;if(first?.valide_at)x.valide_at=first.valide_at}renderPartner()}}catch(_){} }
async function admin(options={}){
 const host=$('hc-com-admin'),g=epoch;if(!host||!valid(g,'admin'))return;
 if(options.force){adminEditing=false;adminSignature=null;}else if(adminEditing||adminAction)return;
 if(adminLoading&&!options.force)return adminLoading;
 const req=++adminRequest;
 if(!host.children.length)host.append(node('p','Chargement…'));
 const run=(async()=>{try{
  const list=await rpc('hc_newsletters_admin');if(!valid(g,'admin')||req!==adminRequest||adminEditing||adminAction)return;
  renderAdmin(host,list||[]);
 }catch(e){if(!valid(g,'admin')||req!==adminRequest||adminEditing||adminAction)return;
  const existing=host.querySelector('[data-newsletter-list]');if(!existing)host.replaceChildren(node('p','Newsletters indisponibles.'),btn('Réessayer',()=>admin({force:true})));
  else{let warning=host.querySelector('[data-newsletter-warning]');if(!warning){warning=node('p','Actualisation momentanément indisponible. Les dernières informations restent affichées.','hc-com-meta');warning.dataset.newsletterWarning='';host.prepend(warning);}}
 }finally{if(req===adminRequest)adminLoading=null;}})();adminLoading=run;return run;
}
function renderAdmin(host,list){
 // Ne pas reconstruire les cartes à chaque interrogation : on conserve les nœuds, le focus et l’ouverture par identifiant.
 const signature=JSON.stringify(list);
 const warning=host.querySelector('[data-newsletter-warning]');if(warning)warning.remove();
 let container=host.querySelector('[data-newsletter-list]');if(container&&signature===adminSignature)return;
 if(!container){container=node('div');container.dataset.newsletterList='';host.replaceChildren(btn('Créer une newsletter',()=>edit(host,null),'btn btn-primary'),container);}
 adminSignature=signature;
 const records=new Map(Array.from(container.querySelectorAll('[data-newsletter-id]')).map(c=>[c.dataset.newsletterId,c]));
 const active=new Set();let next=container.firstElementChild;
 for(const row of list){const id=String(row.id);active.add(id);let card=records.get(id);if(!card){card=createAdminCard(id);}
  updateAdminCard(card,row);
  if(card!==next)container.insertBefore(card,next);next=card.nextElementSibling;
 }
 for(const [id,card] of records)if(!active.has(id))card.remove();
 const empty=container.querySelector('[data-newsletter-empty]');if(!list.length&&!empty){const p=node('p','Aucune newsletter. Créez votre première newsletter.');p.dataset.newsletterEmpty='';container.append(p);}else if(list.length&&empty)empty.remove();
}
function createAdminCard(id){
 const card=node('article',null,'hc-com-card');card.dataset.newsletterId=id;
 const title=node('h3'),meta=node('p',null,'hc-com-meta'),count=node('p'),detail=node('div',null,'hc-com-admin-detail');
 const disclosure=btn('Voir le contenu',()=>{const open=disclosure.getAttribute('aria-expanded')!=='true';disclosure.setAttribute('aria-expanded',String(open));body.hidden=!open;disclosure.textContent=open?'Masquer le contenu':'Voir le contenu';},'btn btn-outline hc-com-content-toggle');
 disclosure.setAttribute('aria-expanded','false');const body=node('p',null,'hc-com-texte');body.id='hc-com-content-'+id;body.hidden=true;disclosure.setAttribute('aria-controls',body.id);detail.append(disclosure,body);
 const actions=node('div');card.append(title,meta,count,detail,actions);card.newsletterParts={title,meta,count,body,actions};return card;
}
function updateAdminCard(card,a){
 const sig=JSON.stringify(a);if(card.newsletterSignature===sig)return;card.newsletterSignature=sig;card.newsletterRow=a;
 const {title,meta,count,body,actions}=card.newsletterParts;const state=a.archive_at?'Archivée':a.publie_at?'Publiée':'Brouillon';
 const put=(el,text)=>{if(el.textContent!==text)el.textContent=text;};
 put(title,a.titre);put(meta,state+' · '+audience(a)+' · '+date(a.archive_at||a.publie_at||a.cree_at));put(body,a.contenu);
 count.hidden=!a.publie_at;if(a.publie_at)put(count,'Destinataires : '+a.destinataires+' · Affichées : '+a.recus+' · Confirmées : '+a.valides);
 if(actions.dataset.newsletterState!==state){actions.dataset.newsletterState=state;actions.replaceChildren();if(!a.publie_at)actions.append(btn('Modifier le brouillon',()=>edit($('hc-com-admin'),card.newsletterRow)),btn('Publier',()=>publish(card.newsletterRow),'btn btn-primary'));else if(!a.archive_at)actions.append(btn('Archiver',()=>confirmAdminAction(card.newsletterRow,'archive')));}
}
function adminDialog(){
 if(adminDlg)return adminDlg;
 adminDlg=node('dialog',null,'hc-com-dialog hc-com-admin-dialog');adminDlg.setAttribute('aria-labelledby','hc-com-admin-dialog-title');adminDlg.addEventListener('cancel',e=>{e.preventDefault();cancelAdminAction()});document.body.append(adminDlg);return adminDlg;
}
function cancelAdminAction(){if(adminAction?.busy)return;adminAction=null;if(adminDlg?.open)adminDlg.close();}
function actionValid(action){return adminAction===action&&valid(action.g,'admin')&&adminDlg?.open;}
function publish(a){confirmAdminAction(a,'publish');}
function confirmAdminAction(a,mode){
 // Ouverture synchrone dès le clic : aucun confirm() après la requête réseau.
 if(currentRole!=='admin'||adminAction||adminDlg?.open)return;
 const d=adminDialog(),action={g:epoch,id:a.id,mode,busy:false,expected:null};adminAction=action;
 const heading=node('h2',mode==='publish'?'Publier la newsletter':'Archiver la newsletter');heading.id='hc-com-admin-dialog-title';
 const info=node('p','« '+a.titre+' »','hc-com-admin-subject'),target=node('p','Destinataires : '+audience(a),'hc-com-meta');
 const explain=node('p',mode==='publish'?'La liste sera figée à la publication. Le texte ne pourra plus être modifié.':'Les confirmations déjà enregistrées sont conservées. Cette newsletter ne sera plus visible des partenaires.','hc-com-meta');
 const live=node('p','', 'hc-com-admin-status');live.setAttribute('role','status');live.setAttribute('aria-live','polite');
 const controls=node('div',null,'hc-com-admin-actions'),cancel=btn('Annuler',cancelAdminAction),confirmBtn=btn(mode==='publish'?'Publier':'Archiver',submit,'btn btn-primary'),retry=btn('Réessayer',preview);
 retry.hidden=true;confirmBtn.disabled=mode==='publish';controls.append(cancel,confirmBtn);d.replaceChildren(heading,info,target,explain,live,retry,controls);d.showModal();cancel.focus();
 function status(message,error=false){live.textContent=message;live.classList.toggle('hc-com-error',error);}
 async function preview(){
  if(!actionValid(action)||action.busy)return;action.expected=null;retry.hidden=true;confirmBtn.disabled=true;status('Calcul des destinataires…');
  // Un numéro de requête invalide les réponses précédentes même après annulation.
  const request=action.previewRequest=(action.previewRequest||0)+1;
  try{const n=await rpc('hc_newsletter_apercu',{p_id:a.id});if(!actionValid(action)||action.previewRequest!==request)return;
   if(!Number.isSafeInteger(n)||n<1){status(n===0?'Aucun destinataire actif pour cette audience.':'Aperçu indisponible.',true);retry.hidden=false;return;}
   action.expected=n;status(n+' destinataire'+(n===1?'':'s')+' actuellement éligible'+(n===1?'':'s'));confirmBtn.disabled=false;
  }catch(e){if(actionValid(action)&&action.previewRequest===request){status('Impossible de calculer les destinataires. Réessayez.',true);retry.hidden=false;}}
 }
 async function submit(){
  if(!actionValid(action)||action.busy||(mode==='publish'&&action.expected===null))return;
  action.busy=true;confirmBtn.disabled=true;cancel.disabled=true;retry.hidden=true;status(mode==='publish'?'Publication en cours…':'Archivage en cours…');
  try{if(mode==='publish')await rpc('hc_newsletter_publier',{p_id:a.id,p_nombre_attendu:action.expected});else await rpc('hc_communication_archiver',{p_id:a.id});
   if(!actionValid(action))return;action.busy=false;cancelAdminAction();await admin({force:true});
  }catch(e){if(!actionValid(action))return;action.busy=false;cancel.disabled=false;
   if(mode==='publish'){action.expected=null;confirmBtn.disabled=true;status((e.message||'Publication impossible.')+' Actualisez le nombre de destinataires avant de confirmer à nouveau.',true);retry.hidden=false;}
   else{status('Archivage impossible. Réessayez.',true);confirmBtn.disabled=false;}
  }
 }
 if(mode==='publish')preview();
}
async function edit(host,a){
 adminEditing=true;adminRequest++;adminLoading=null;adminSignature=null;const g=epoch, editReq=adminRequest;host.replaceChildren(btn('← Retour aux newsletters',()=>admin({force:true})),node('p','Chargement des destinataires…'));
 let targets;try{targets=await rpc('hc_newsletters_cibles')}catch(e){if(valid(g,'admin')&&adminEditing&&editReq===adminRequest)host.replaceChildren(btn('← Retour aux newsletters',()=>admin({force:true})),node('p','Destinataires indisponibles. Réessayez.'));return}
 if(!valid(g,'admin')||!host.isConnected||!adminEditing||editReq!==adminRequest)return;
 host.replaceChildren(btn('← Retour aux newsletters',()=>admin({force:true})));const form=node('form',null,'hc-com-card'),title=node('input'),body=node('textarea'),select=node('select'),person=node('select'),info=node('p');
 title.required=true;title.maxLength=120;title.value=a?.titre||'';body.required=true;body.maxLength=8000;body.rows=8;body.value=a?.contenu||'';
 select.append(new Option('Tous les partenaires actifs',''));Object.entries(CONV_LIB_METIER).forEach(([k,v])=>select.append(new Option(v,k)));select.append(new Option('Un partenaire en particulier','__individuel'));select.value=a?.partenaire_cible?'__individuel':a?.metier||'';
 const search=node('input');search.type='search';search.placeholder='Nom ou référence PART';person.append(new Option('Sélectionnez un partenaire',''));for(const t of targets||[])person.append(new Option(t.nom+' · '+(t.reference||'Référence non renseignée'),t.id));
 if(a?.partenaire_cible&&!Array.from(person.options).some(o=>o.value===a.partenaire_cible)){const o=new Option((a.partenaire_nom||'Partenaire')+' · indisponible',a.partenaire_cible);o.disabled=true;person.append(o)}person.value=a?.partenaire_cible||'';
 for(const [label,control] of [['Titre',title],['Destinataires',select],['Rechercher un partenaire',search],['Partenaire',person],['Message',body]]){const l=node('label',label);control.id='hc-newsletter-field-'+form.children.length;l.htmlFor=control.id;control.setAttribute('aria-label',label);l.append(control);form.append(l)}
 const targetLabel=person.parentElement,searchLabel=search.parentElement;function sync(){const individual=select.value==='__individuel';targetLabel.hidden=searchLabel.hidden=!individual;person.disabled=!individual;person.required=individual;}select.addEventListener('change',sync);sync();const allOptions=Array.from(person.options).map(o=>o.cloneNode(true));search.addEventListener('input',()=>{const selected=person.value,q=search.value.trim().toLocaleLowerCase('fr-FR').normalize('NFD').replace(/[\u0300-\u036f]/g,'');person.replaceChildren(...allOptions.filter(o=>!o.value||o.value===selected||o.text.toLocaleLowerCase('fr-FR').normalize('NFD').replace(/[\u0300-\u036f]/g,'').includes(q)).map(o=>o.cloneNode(true)));person.value=selected;});
 const save=node('button','Enregistrer le brouillon','btn btn-primary');save.type='submit';form.append(node('p','La newsletter ne sera affichée qu’après publication. Aucun e-mail ni SMS ne sera envoyé.','hc-com-meta'),info,save);
 form.addEventListener('submit',async e=>{e.preventDefault();save.disabled=true;const ind=select.value==='__individuel';try{await rpc('hc_newsletter_brouillon',{p_id:a?.id||null,p_titre:title.value,p_contenu:body.value,p_metier:ind?null:select.value||null,p_partenaire:ind?person.value:null});if(valid(g,'admin')&&adminEditing&&editReq===adminRequest)await admin({force:true})}catch(e){if(valid(g,'admin')&&adminEditing&&editReq===adminRequest){info.textContent=e.message;save.disabled=false;}}});host.append(form)
}
async function openById(id){const g=epoch;if(!valid(g,'convoyeur'))return false;try{const result=await rpc('hc_communications_mes_annonces');if(!valid(g,'convoyeur'))return false;annonces=result||[];renderPartner();const a=annonces.find(x=>x.id===id);if(!a)return false;if(dlg?.open){if(writing)return false;dismiss();}await openAnnouncement(a);return true;}catch(_){return false;}}
async function profile(pid){const host=$('hc-com-profil');if(!host||currentRole!=='admin')return;const g=epoch;try{const rows=await rpc('hc_communications_partenaire_admin',{p_partenaire:pid});if(!valid(g,'admin')||$('hc-com-profil')!==host)return;host.replaceChildren();for(const a of rows||[]){const e=node('article',null,'hc-com-card');e.append(node('strong',a.titre),node('p',status(a)+(a.archive_at?' · Archivée':'')),node('small','Réception : '+date(a.recu_at)+' · Validation : '+date(a.valide_at),'hc-com-meta'));host.append(e)}if(!rows?.length)host.append(node('p','Aucune newsletter attribuée.'))}catch(e){if($('hc-com-profil')===host)host.textContent='Historique des newsletters indisponible.'}}
window.HCCommunications={start,reset,admin,partner:()=>loadPartner(false),profile,openById};
})();
