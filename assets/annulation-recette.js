/* PR6 / V58 — intégration de recette exclusivement locale. Aucun appel Supabase,
   aucun transport par défaut, aucun effet financier. */
(function(){
 'use strict';
 const local=()=>['localhost','127.0.0.1','[::1]'].includes(location.hostname)&&location.protocol==='http:';
 const transport=()=>{const t=window.HCAnnulationLocalTransport;return local()&&t?.recetteLocale===true&&typeof t.role==='function'&&typeof t.session==='function'?t:null;};
 const uuid=s=>typeof s==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
 const active=()=>!!transport();
 const eligible=m=>active()&&uuid(m?.id)&&m.type_mission==='convoyage'&&['acceptee','annulee'].includes(m.statut);
 const button=(m,role)=>eligible(m)?'<button type="button" class="btn btn-sm btn-outline hc-annulation-action" data-hc-annulation="'+m.id+'" data-hc-annulation-role="'+(['admin','convoyeur','client'].includes(role)?role:'')+'">'+(m.statut==='annulee'?'Dossier d’annulation':'Annulation (recette)')+'</button>':'';
 const raisons={insuffisant:'Justificatif insuffisant',incomplet:'Document incomplet ou illisible',date:'Date ou heure non concordante',autre:'Autre motif (précision obligatoire)'};
 // Libellés identiques au référentiel V56, aucune donnée libre dans le mail.
 const messages={insuffisant:'Les éléments transmis ne permettent pas de justifier votre annulation tardive au regard de votre contrat.',incomplet:'Le document transmis est incomplet ou illisible et ne permet pas de vérifier le motif de votre annulation.',date:'Le justificatif transmis ne permet pas d’établir un empêchement à la date ou à l’heure de la mission.',autre:'Le motif précis de la décision est consultable dans votre espace partenaire.'};
 const states={a_examiner:'Justificatif à examiner',justifie:'Justificatif accepté · aucune pénalité',penalite_decidee_fictive:'Pénalité appliquée en recette · aucune dette réelle',sans_indemnite:'Annulation sans indemnité',indemnite_a_preparer:'Indemnité à préparer',contestee:'Pénalité contestée · règlement suspendu',annulee:'Mission annulée',demande_enregistree:'Demande enregistrée · en cours de traitement'};
 const euros=n=>(Number(n)/100).toLocaleString('fr-FR',{style:'currency',currency:'EUR'});
 const create=(tag,text,attrs={})=>{const e=document.createElement(tag);if(text!=null)e.textContent=text;for(const [k,v] of Object.entries(attrs))e.setAttribute(k,v);return e;};
 let sequence=0,dialog,current;const privateUrls=new Set();
 function close(){sequence++;current=null;for(const url of privateUrls)URL.revokeObjectURL(url);privateUrls.clear();if(dialog?.open)dialog.close();dialog?.remove();dialog=null;}
 function panel(){if(dialog?.isConnected)return dialog;dialog=create('dialog',null,{class:'hc-annulation-dialog','aria-labelledby':'hc-annulation-titre'});
   dialog.addEventListener('cancel',e=>{e.preventDefault();close();});
   document.body.append(dialog);dialog.showModal();return dialog;}
 function sync(){const p=panel();p.replaceChildren();const head=create('div',null,{class:'hc-annulation-head'});head.append(create('h2','Annulation de mission',{id:'hc-annulation-titre'}));const x=create('button','Fermer',{type:'button',class:'btn btn-outline','aria-label':'Fermer'});x.onclick=close;head.append(x);p.append(head,create('p','RECETTE LOCALE · Aucun effet financier',{class:'hc-annulation-note'}));return p;}
 const validateContext=(ctx,role)=>ctx&&ctx.ok===true&&ctx.role===role;
 function roleStillValid(m,role,token){return sequence===token&&current?.mission===m&&current?.role===role&&active()&&transport().role()===role&&transport().session()===current.session;}
 function status(msg,err=false){if(!dialog?.open)return;let e=dialog.querySelector('[data-hc-annulation-status]');if(!e){e=create('p',null,{'data-hc-annulation-status':'',role:'status'});dialog.append(e);}e.className=err?'hc-annulation-error':'hc-annulation-status';e.textContent=msg;}
 function control(label,type,attrs){const wrap=create('label',label,{class:'hc-annulation-field'}),field=create(type,null,attrs);wrap.append(field);dialog.append(wrap);return field;}
 function action(label,fn,outline=false){const b=create('button',label,{type:'button',class:'btn '+(outline?'btn-outline':'btn-primary')});b.onclick=async()=>{if(!current||current.busy)return;const s=current;if(!roleStillValid(s.mission,s.role,s.token)){close();return;}s.busy=true;const buttons=[...dialog.querySelectorAll('button:not([aria-label="Fermer"])')];buttons.forEach(x=>x.disabled=true);try{await fn();}catch(e){if(current===s)status('Action non confirmée : '+(e.message||'réessayez')+'. Aucun renvoi automatique.',true);}finally{if(current===s){s.busy=false;buttons.forEach(x=>x.disabled=false);}}};dialog.append(b);return b;}
 async function refresh(s){if(roleStillValid(s.mission,s.role,s.token)){try{await load(s);await transport()?.refresh?.(s.role);}catch(e){if(current===s)status('Actualisation indisponible. Rouvrez ce dossier.',true);}}}
 async function load(s){const c=await transport().context(s.mission,s.role);if(!roleStillValid(s.mission,s.role,s.token))return;sync();if(!validateContext(c,s.role)){status(c?.raison||'Mission indisponible. Aucun changement.',true);return;}dialog.append(create('strong',c.reference||'Mission'));if(c.dossier){renderDossier(c.dossier,s);return;}
   dialog.append(create('p','La date de prise en charge et le montant sont contrôlés par le serveur.'));
   if(c.depart)dialog.append(create('p','Prise en charge : '+new Date(c.depart).toLocaleString('fr-FR',{timeZone:'Europe/Paris'})));
   if(s.role==='admin')dialog.append(create('p',c.taux?'Indemnité à préparer : '+c.taux+' % · '+euros(c.montant_centimes):'Aucune indemnité selon le délai calculé.'));
   if(s.role==='convoyeur')dialog.append(create('p',c.preuve_requise?'Un justificatif est obligatoire. Une pénalité de '+euros(c.montant_centimes)+' sera décidée uniquement après examen.':'Annulation sans pénalité au délai calculé.'));
   const motif=control('Motif de l’annulation', 'textarea',{maxlength:'2000',rows:'3'});
   let file=null;if(s.role==='convoyeur'&&c.preuve_requise){file=control('Justificatif confidentiel (PDF, max. 5 Mo)','input',{type:'file',accept:'application/pdf,.pdf',required:'required'});}
   action(s.role==='convoyeur'?'Transmettre pour examen':'Enregistrer l’annulation',async()=>{
      if(!roleStillValid(s.mission,s.role,s.token))return;if(motif.value.trim().length>2000)throw Error('Motif trop long');
      let preuve=null;if(file){const f=file.files?.[0];if(!motif.value.trim()||!f)throw Error('Motif et justificatif obligatoires');if(f.size===0||f.size>5*1024*1024||f.type!=='application/pdf')throw Error('PDF non valide');preuve=await transport().upload(s.mission,s.request,f);}
      if(!roleStillValid(s.mission,s.role,s.token))return;
      await transport().demande({mission:s.mission,demande:s.request,initiateur:s.role==='admin'?'helixcar':s.role,motif:motif.value.trim()||null,preuve});await refresh(s);
   });
 }
 function renderDossier(d,s){
   dialog.append(create('h3',states[d.etat]||'État à vérifier'));
   if(d.finalisee)dialog.append(create('p','Annulation finalisée en recette.'));
   else dialog.append(create('p','Demande enregistrée. La mission n’est pas encore finalisée.'));
   if(s.role==='client')return;
   if(d.montant_centimes!=null)dialog.append(create('p',(d.initiateur==='convoyeur'?'Pénalité fictive : ':'Indemnité à préparer : ')+d.taux+' % · '+euros(d.montant_centimes)));
   if(d.motif_demande)dialog.append(create('p','Motif transmis : '+d.motif_demande));
   if(d.motif_decision&&messages[d.motif_decision])dialog.append(create('p',messages[d.motif_decision]));
   if(d.motif_decision==='autre'&&d.precision_decision)dialog.append(create('p','Précision : '+d.precision_decision));
   if(d.ligne_etat==='bloque_contestation')dialog.append(create('p','Toute compensation est bloquée.'));
   if(s.role==='admin'&&d.preuve_deposee)action('Consulter le justificatif privé',async()=>{const blob=await transport().preuve(d.id);if(!roleStillValid(s.mission,s.role,s.token))return;const u=URL.createObjectURL(blob);privateUrls.add(u);const a=create('a','Télécharger le justificatif PDF fictif',{href:u,download:'justificatif-recette.pdf',class:'btn btn-outline'});dialog.append(a);setTimeout(()=>{if(a.isConnected)a.remove();URL.revokeObjectURL(u);privateUrls.delete(u);},30000);},true);
   if(s.role==='admin'&&d.etat==='a_examiner'){
      const motif=control('Motif du refus','select',{required:'required'});motif.append(create('option','Choisir un motif',{value:''}));for(const [k,v] of Object.entries(raisons))motif.append(create('option',v,{value:k}));const precision=control('Précision (si autre motif)','textarea',{maxlength:'2000',rows:'3'});precision.parentElement.hidden=true;
      motif.onchange=()=>{precision.parentElement.hidden=motif.value!=='autre';};const preview=create('p','Le motif sera généré automatiquement.',{class:'hc-annulation-note'});dialog.append(preview);
      motif.addEventListener('change',()=>preview.textContent=messages[motif.value]||'Le motif sera généré automatiquement.');
      action('Accepter le justificatif',async()=>{await transport().decision({dossier:d.id,accepte:true});await refresh(s);},true);
      action('Refuser et appliquer la pénalité (recette)',async()=>{if(!Object.hasOwn(raisons,motif.value))throw Error('Sélectionnez un motif');if(motif.value==='autre'&&!precision.value.trim())throw Error('Précision obligatoire');await transport().decision({dossier:d.id,accepte:false,motif:motif.value,precision:motif.value==='autre'?precision.value.trim():null});await refresh(s);});
   }else if(s.role==='admin'&&!d.finalisee){
      action('Finaliser l’annulation de la mission (recette)',async()=>{await transport().finalise(d.id);await refresh(s);});
   }
   if(s.role==='convoyeur'&&d.etat==='penalite_decidee_fictive'){
      const motif=control('Motif de la contestation','textarea',{maxlength:'2000',rows:'3',required:'required'});
      action('Contester la décision',async()=>{if(!motif.value.trim())throw Error('Motif obligatoire');await transport().conteste(d.id,motif.value.trim());await refresh(s);});
   }
 }
 async function open(mission,role){if(!active()||!uuid(mission)||transport().role()!==role||!transport().session())return false;close();const s={mission,role,session:transport().session(),request:crypto.randomUUID(),token:++sequence,busy:false};current=s;sync();status('Chargement…');try{await load(s);}catch(e){if(roleStillValid(mission,role,s.token))status('Dossier indisponible. Aucun changement.',true);}return true;}
 document.addEventListener('click',e=>{const b=e.target.closest?.('[data-hc-annulation]');if(b&&active()){e.preventDefault();open(b.dataset.hcAnnulation,b.dataset.hcAnnulationRole);}});
 // Fermeture des données privées au changement de compte, rôle ou expiration.
 setInterval(()=>{if(current&&(!active()||transport().role()!==current.role||transport().session()!==current.session))close();},250);
 window.HCAnnulationRecette=Object.freeze({active,eligible,button,open,close});
})();
