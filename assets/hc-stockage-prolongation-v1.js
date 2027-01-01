/* Prolongation de stockage direct — candidat recette, aucun paiement ni envoi. */
(function(root){
'use strict';
const textDate=d=>typeof d==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(d)?d.split('-').reverse().join('/'):String(d||'');
const money=c=>new Intl.NumberFormat('fr-FR',{style:'currency',currency:'EUR'}).format(Number(c||0)/100);
const LABEL={proposee:'En attente de votre décision',acceptee:'Acceptée · couverture et nouvelle date à confirmer',refusee:'Refusée',retiree:'Retirée',planifiee:'Nouvelle date confirmée'};
function cents(raw){if(typeof raw!=='string'||!/^\d{1,6}(?:[.,]\d{1,2})?$/.test(raw.trim()))return null;const p=raw.trim().replace(',','.').split('.');const n=Number(p[0])*100+Number((p[1]||'').padEnd(2,'0'));return Number.isSafeInteger(n)&&n<=10000000?n:null;}
function valid(d,h,c){return /^\d{4}-\d{2}-\d{2}$/.test(d||'')&&/^([01]\d|2[0-3]):[0-5]\d$/.test(h||'')&&Number.isInteger(c)&&c>=0&&c<=10000000;}
if(typeof module==='object'&&module.exports){module.exports={cents,valid,textDate,money,LABEL};return;}
let epoch=0,rappels=new Set();
function E(t,s){const e=document.createElement(t);if(s)e.textContent=s;return e;}
function btn(label,fn,secondary=false){const b=E('button',label);b.type='button';b.className='btn btn-sm '+(secondary?'btn-outline':'btn-primary');b.addEventListener('click',fn);return b;}
function field(label,type){const l=E('label',label+' '),i=E('input');i.type=type;i.required=true;i.style.cssText='display:block;width:100%;margin:4px 0 10px';l.append(i);return [l,i];}
async function rpc(name,args){let r=await sbAuth.rpc('hc_stockage_prolongation_'+name+'_v1',args);if(r.error)throw new Error('Prolongation momentanément indisponible.');return r.data;}
function notice(code){return ({PROPOSEE:'Proposition enregistrée.',DECISION_ENREGISTREE:'Décision enregistrée. Aucune somme prélevée.',DEJA_ENREGISTREE:'Décision déjà enregistrée.',RETIREE:'Proposition retirée.',PROPOSITION_EN_COURS:'Une proposition est déjà en cours.',PROPOSITION_INVALIDE:'Vérifiez la date, l’heure et le supplément.',HEURE_A_REVOIR:'Choisissez un autre créneau.',PROPOSITION_A_RECONTROLER:'Le dossier a changé ; actualisez.',DOSSIER_A_RECONTROLER:'Le dossier a changé ; actualisez.',PROPOSITION_CADUQUE:'Proposition caduque.',RECETTE_FERMEE:'Recette fermée.'})[code]||'Action non enregistrée. Actualisez le dossier.';}
function draw(section,data,admin,refresh){
 if(data.code==='HORS_SCOPE'){section.remove();return;} section.replaceChildren(E('h4','Prolongation du stockage'));
 const status=E('p');status.setAttribute('role','status');
 section.append(E('small','Recette · aucun paiement automatique'),status);
 if(data.code==='OK'){section.append(E('p','Fin du stockage actuellement prévue : '+textDate(data.date_fin)+' à '+data.heure_fin+'.'));if(data.rappel)section.append(E('p','Échéance dans les prochaines 24 heures. Contactez HelixCar si une prolongation est nécessaire.'));}
 else section.append(E('p','Dossier à vérifier avant toute modification du planning.'));
 const history=Array.isArray(data.historique)?data.historique:[];
 async function run(b,fn){b.disabled=true;try{const result=await fn();status.textContent=notice(result?.code);await refresh();}catch(e){status.textContent=e.message;}finally{b.disabled=false;}}
 for(const p of history){
   const f=E('div');f.style.cssText='margin-top:10px;padding:12px;border:1px solid #d5e0eb;border-radius:10px';
   f.append(E('strong',LABEL[p.etat]||p.etat),E('p','Date demandée : '+textDate(p.date_apres)+' à '+p.heure_apres+' · Supplément total : '+money(p.montant_centimes)),E('p',p.texte));
   if(p.etat==='acceptee')f.append(E('p','Prolongation acceptée. Date non encore effective : preuve de couverture complémentaire et synchronisation planning à valider.'));
   if(data.code==='OK'&&data.scope_ouvert&&p.etat==='proposee'){
     if(admin){const reason=E('textarea');reason.placeholder='Motif du retrait de la proposition';reason.maxLength=300;f.append(reason);
       const b=btn('Retirer la proposition',()=>run(b,()=>rpc('retirer',{p_id:p.id,p_motif:reason.value})),true);f.append(b);}
     else{const check=E('input');check.type='checkbox';const label=E('label',' J’ai lu la proposition et son supplément.');label.prepend(check);const a=btn('Accepter la prolongation',()=>run(a,()=>rpc('decider',{p_id:p.id,p_decision:'acceptee',p_version_texte:p.version_texte,p_empreinte:p.empreinte})));a.disabled=true;check.onchange=()=>a.disabled=!check.checked;
       const r=btn('Refuser',()=>run(r,()=>rpc('decider',{p_id:p.id,p_decision:'refusee',p_version_texte:p.version_texte,p_empreinte:p.empreinte})),true);f.append(label,E('br'),a,r);}
   }
   section.append(f);
 }
 if(admin&&data.code==='OK'&&data.scope_ouvert&&!history.some(p=>['proposee','acceptee'].includes(p.etat))){
  const [dl,d]=field('Nouvelle date','date'),[hl,h]=field('Nouvelle heure','time'),[cl,c]=field('Supplément total TTC en EUR','text');c.inputMode='decimal';c.placeholder='0,00';h.value=data.heure_fin;d.min=data.date_fin;
  section.append(dl,hl,cl);
  const b=btn('Préparer la proposition',()=>{let n=cents(c.value);if(!valid(d.value,h.value,n)){status.textContent='Vérifiez la date, l’heure et le montant.';return;}run(b,()=>rpc('proposer',{p_client_id:data.client_id,p_empreinte:data.empreinte,p_date:d.value,p_heure:h.value,p_montant_centimes:n}));});
  section.append(b,E('p','L’acceptation ne déclenche ni encaissement ni changement automatique des rendez-vous.'));
 }
}
async function mount(id,container,admin){if(!container||!id||container.querySelector('[data-hc-stockage-prolongation]'))return;
 const t=epoch,section=E('section');section.dataset.hcStockageProlongation=id;section.style.cssText='margin-top:12px;padding:14px;border:1px solid #d5e0eb;border-radius:10px';container.append(section);
 async function refresh(){try{const d=await rpc('lire',{p_client_id:id});if(t!==epoch||!section.isConnected)return;draw(section,d,admin,refresh);}catch(e){if(section.isConnected&&t===epoch)section.remove();}}
 await refresh();
}
root.HCStockageProlongation={
 async planningLoad(){const t=epoch;try{const d=await rpc('rappels',{});if(t===epoch)rappels=new Set((Array.isArray(d)?d:[]).map(x=>String(x.evenement)));}catch{if(t===epoch)rappels.clear();}},
 planningBadge(row){return row?.clientPassage&&row?.plan?.kind==='apres_stockage'&&rappels.has(String(row.id))?'<p class="hc-planning-warning">Fin du stockage dans les prochaines 24 heures. Vérifier si une prolongation est nécessaire.</p>':'';},
 async client(demandes,zone){if(currentRole!=='client')return;for(const d of demandes||[]){if(d.type_service!=='stockage')continue;const card=Array.from(zone.querySelectorAll('article[data-demande]')).find(el=>el.dataset.demande===String(d.id));if(card)await mount(d.id,card,false);}},
 async admin(d,zone){if(currentRole!=='admin'||d?.type_service!=='stockage')return;await mount(d.id,zone,true);}};
root.addEventListener('hc-session-fermee',()=>{epoch++;rappels.clear();document.querySelectorAll('[data-hc-stockage-prolongation]').forEach(e=>e.remove());});
})(typeof window==='object'?window:globalThis);
