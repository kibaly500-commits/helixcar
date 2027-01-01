/* HelixCar candidature partenaire stockage — isolation du circuit métiers historique. */
(function(){
'use strict';
const q=(id)=>document.getElementById(id);
const typeLabel={garage:'Garage automobile',exploitant_site_securise:'Exploitant de site sécurisé'};
const stateLabel={nouvelle:'À contacter',contactee:'Contacté',a_verifier:'Vérifications à effectuer',refuse:'Non retenu'};
const transitions={nouvelle:['contactee','refuse'],contactee:['a_verifier','refuse'],a_verifier:['refuse'],refuse:[]};
function el(tag,txt){const n=document.createElement(tag);if(txt!==undefined)n.textContent=txt;return n;}
function button(txt,action){const b=el('button',txt);b.type='button';b.className='btn btn-primary';b.addEventListener('click',action);return b;}
function normalize(f){
 const v=(k)=>String(f[k]??'').trim();
 return {entreprise:v('entreprise'),siren:v('siren').replace(/\s+/g,''),type_site:v('type_site'),contact:v('contact'),email:v('email').toLowerCase(),telephone:v('telephone'),adresse:v('adresse'),code_postal:v('code_postal'),ville:v('ville'),capacite:v('capacite'),confirme_pro:f.confirme_pro===true};
}
function valid(p){
 const len=(v,min,max)=>typeof v==='string'&&v.length>=min&&v.length<=max;
 return p.confirme_pro===true&&Object.hasOwn(typeLabel,p.type_site)&&len(p.entreprise,2,150)&&/^[0-9]{9}$/.test(p.siren)&&p.siren!=='000000000'&&len(p.contact,2,120)&&len(p.email,5,200)&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(p.email)&&len(p.telephone,7,25)&&/^[+0-9 ().-]+$/.test(p.telephone)&&len(p.adresse,3,180)&&/^[0-9]{5}$/.test(p.code_postal)&&len(p.ville,2,100)&&/^[1-9][0-9]{0,3}$/.test(p.capacite)&&Number(p.capacite)<=5000;
}
function mountApplicant(){
 const list=q('conv-metiers-liste');if(!list||q('hc-stockage-applicant'))return;
 const card=el('div');card.id='hc-stockage-applicant';card.style.cssText='padding:14px;border:1px solid #d6e0eb;border-radius:12px;background:#f4f8fc;margin-bottom:12px';
 card.append(el('strong','Partenaire de stockage automobile'),el('p','Réservé aux garages automobiles et exploitants de sites sécurisés. Une candidature ne donne accès à aucune mission.'));
 const dlg=el('dialog');dlg.id='hc-stockage-dialog';dlg.style.cssText='max-width:min(560px,92vw);width:100%;max-height:88vh;overflow:auto;border:1px solid #d6e0eb;border-radius:12px;padding:22px;color:#12233e;background:white;z-index:9999';
 const form=el('form');form.append(el('h2','Devenir partenaire de stockage automobile'),el('p','Après réception : contact, vérification sur place, contrat et attestation d’assurance couvrant les véhicules confiés. Aucun compte n’est activé.'));
 const fields=[['entreprise','Raison sociale','text',150],['siren','SIREN (9 chiffres)','text',9],['contact','Nom et prénom du référent','text',120],['email','Adresse e-mail professionnelle','email',200],['telephone','Téléphone','tel',25],['adresse','Adresse du site de stockage','text',180],['code_postal','Code postal','text',5],['ville','Ville','text',100],['capacite','Capacité de stockage (véhicules)','number',4]];
 const sel=el('select');sel.name='type_site';sel.required=true;
 for(const [k,v] of [['','Choisissez le type de site'],...Object.entries(typeLabel)]){const op=el('option',v);op.value=k;sel.append(op)}
 const label=el('label','Type de site professionnel'); label.style.cssText='display:block;margin:10px 0'; sel.style.cssText='display:block;width:100%;box-sizing:border-box;padding:10px;border:1px solid #c9d6e4;border-radius:6px';label.append(sel);form.append(label);
 for(const [name,title,type,max] of fields){const l=el('label',title);const input=el('input');input.name=name;input.type=type;input.required=true;if(type==='number'){input.min='1';input.max='5000';input.step='1'}else{input.maxLength=max}if(name==='siren'||name==='code_postal')input.inputMode='numeric';l.style.cssText='display:block;margin:10px 0';input.style.cssText='display:block;width:100%;box-sizing:border-box;padding:10px;border:1px solid #c9d6e4;border-radius:6px';l.append(input);form.append(l)}
 const confirmLabel=el('label');const check=el('input');check.type='checkbox';check.name='confirme_pro';check.required=true;confirmLabel.append(check,document.createTextNode(' Je représente un garage ou un exploitant professionnel de site sécurisé.'));form.append(confirmLabel);
 const status=el('p');status.setAttribute('role','status');form.append(status);
 const send=el('button','Transmettre ma candidature');send.type='submit';send.className='btn btn-primary';const actions=el('div');actions.style.cssText='display:flex;flex-wrap:wrap;gap:8px;margin-top:12px';actions.append(send,button('Fermer',()=>dlg.close()));form.append(actions);
 let sending=false;
 form.addEventListener('submit',async e=>{e.preventDefault();if(sending)return;const data=Object.fromEntries(new FormData(form));data.confirme_pro=check.checked;const payload=normalize(data);if(!valid(payload)){status.textContent='Vérifiez les renseignements de votre entreprise et du site.';return;}if(typeof _sb==='undefined'||!_sb||typeof _sb.rpc!=='function'){status.textContent='Service momentanément indisponible.';return;}sending=true;send.disabled=true;status.textContent='Transmission en cours…';try{const r=await _sb.rpc('hc_stockage_candidature_deposer_v1',{p_payload:payload});if(!r.error&&r.data?.ok){status.textContent='Votre candidature a été reçue. Si elle est retenue pour la suite, notre équipe vous contactera afin d’organiser une visite de votre site de stockage. Aucun accès aux missions avant validation.';form.reset();}else{status.textContent=r.data?.code==='RECRUTEMENT_NON_OUVERT'?'Les candidatures stockage ne sont pas encore ouvertes.':'Votre candidature n’a pas été enregistrée. Vérifiez vos données et réessayez.';}}catch(e){status.textContent='Votre candidature n’a pas été enregistrée. Réessayez.';}finally{sending=false;send.disabled=false;}});
 dlg.append(form);document.body.append(dlg);card.append(button('Postuler au stockage',()=>{if(typeof dlg.showModal!=='function')return;for(const [field,value] of [['contact',[(q('conv-prenom')||{}).value,(q('conv-nom')||{}).value].filter(Boolean).join(' ')],['email',(q('conv-email')||{}).value],['telephone',(q('conv-tel')||{}).value]]){if(!form.elements[field].value&&value)form.elements[field].value=value;}dlg.showModal();}));list.before(card);
}
function mountAdmin(){
 const page=q('page-admin-candidatures');if(!page||q('hc-stockage-admin'))return;
 const panel=el('section');panel.className='card';panel.id='hc-stockage-admin';panel.style.cssText='padding:18px;margin-bottom:16px';
 panel.append(el('h3','Candidatures partenaires de stockage automobile'),el('p','Contrôles préalables : site visité, contrat signé et assurance de garde valide. Le recrutement progressif ne permet actuellement aucune activation.'));
 const results=el('div');results.setAttribute('role','status');let serial=0;
 async function refresh(){if(typeof currentRole==='undefined'||currentRole!=='admin'||typeof sbAuth==='undefined'||!sbAuth)return;const ticket=++serial;results.textContent='Chargement…';try{const r=await sbAuth.rpc('hc_stockage_candidatures_admin_v1');if(ticket!==serial||currentRole!=='admin')return;if(r.error)throw Error();results.replaceChildren();if(!Array.isArray(r.data)||!r.data.length){results.textContent='Aucune candidature de stockage.';return;}for(const c of r.data){const block=el('article');block.style.cssText='border-top:1px solid #d6e0eb;margin:12px 0;padding-top:12px';block.append(el('strong',c.entreprise+' · '+(stateLabel[c.statut]||'À vérifier')),el('p',(typeLabel[c.type_site]||'Site professionnel')+' · SIREN '+c.siren+' · '+c.capacite+' places'),el('p',c.adresse+', '+c.code_postal+' '+c.ville),el('p',c.contact+' — '+c.email+' — '+c.telephone));const available=transitions[c.statut]||[];if(available.length){const reason=el('textarea');reason.rows=2;reason.maxLength=500;reason.placeholder='Motif / compte-rendu du contact';reason.setAttribute('aria-label','Motif de la décision');block.append(reason);for(const next of available){const btn=button(stateLabel[next],async()=>{if(reason.value.trim().length<3){reason.focus();return;}btn.disabled=true;try{const rr=await sbAuth.rpc('hc_stockage_candidature_transition_v1',{p_id:c.id,p_statut_attendu:c.statut,p_nouveau:next,p_motif:reason.value.trim()});if(rr.error||!rr.data?.ok)throw Error();await refresh();}catch(e){btn.disabled=false;const msg=el('p','Décision non enregistrée. Actualisez le dossier.');block.append(msg);}});if(next==='refuse')btn.className='btn btn-danger';block.append(btn);}}results.append(block);}}catch(e){if(ticket===serial)results.textContent='Candidatures de stockage indisponibles.';}}
 panel.append(button('Actualiser les candidatures de stockage',refresh),results);page.prepend(panel);
 window.addEventListener('hc-session-fermee',()=>{serial++;results.replaceChildren();});
}
if(typeof module!=='undefined'&&module.exports){module.exports={normalize,valid,transitions};return;}
function start(){mountApplicant();mountAdmin();}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start,{once:true});else start();
})();