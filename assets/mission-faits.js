/* Affichage de faits enregistrés : aucun montant ou horaire inventé. */
(function(root){
  'use strict';
  function montant(v){
    if(v==null||String(v).trim()==='')return null;
    const n=Number(v);
    return Number.isFinite(n)&&n>=0?n:null;
  }
  function montantClient(m,preparations,devis){
    const prix=montant(m.prix_ttc);
    if(prix!==null)return {montant:prix,label:'Prix mission TTC'};
    const prep=preparations.get(m.preparation_id);
    const id=prep?.devis_id||m.devis_source_id;
    // Un conflit de liaison ne doit jamais afficher le prix d'un autre dossier.
    if(!id||(prep?.devis_id&&m.devis_source_id&&prep.devis_id!==m.devis_source_id))
      return {montant:null,label:'Montant à vérifier'};
    const d=devis.get(id);
    const total=d&&(!m.client_id||!d.client_id||d.client_id===m.client_id)?montant(d.prix):null;
    return total===null?{montant:null,label:'Montant à vérifier'}:{montant:total,label:'Total devis TTC'};
  }
  function indexConstats(rows){
    const r=new Map();
    for(const row of rows||[]){
      if(!['depart','arrivee','restitution_depart','restitution_arrivee'].includes(row.phase))continue;
      const t=Date.parse(row.created_at);
      if(!Number.isFinite(t))continue;
      const cle=row.mission_id+'/'+row.phase;
      if(!r.has(cle)||t>r.get(cle))r.set(cle,t);
    }
    return r;
  }
  async function chargerConstats(fetchRows,missions){
    const ids=[...new Set(missions.map(m=>m.id).filter(id=>/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id)))];
    const rows=[];
    for(let i=0;i<ids.length;i+=50){
      try{
        rows.push(...await fetchRows('etats_des_lieux?select=mission_id,phase,created_at&mission_id=in.('+ids.slice(i,i+50).join(',')+')'));
      }catch{ /* Absence de preuve : afficher la date prévue ou la date de validation, jamais une date réelle supposée. */ }
    }
    return indexConstats(rows);
  }
  function heureParis(t){
    if(!Number.isFinite(t))return '';
    return new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',day:'2-digit',month:'2-digit',year:'numeric',hour:'2-digit',minute:'2-digit'}).format(new Date(t));
  }
  function dateFacturation(m,constats,surPlace,datePrevue){
    const phase=m.restitution?'restitution_arrivee':'arrivee';
    const reel=!surPlace?heureParis(constats.get(m.id+'/'+phase)):'';
    if(reel)return (m.restitution?'Restitution constatée le ':'Livraison constatée le ')+reel;
    const validation=heureParis(Date.parse(m.prestation_validee_le||m.date_validation_paiement));
    if(validation)return 'Validée le '+validation;
    const prevue=surPlace?m.date_fin_intervention||m.date_intervention:m.restitution?m.date_restitution_arrivee:m.date_livraison;
    return prevue?(surPlace?'Fin prévue le ':m.restitution?'Restitution prévue le ':'Livraison prévue le ')+datePrevue(prevue):'Date de réalisation non renseignée';
  }
  root.HCMissionFaits={montantClient,indexConstats,chargerConstats,heureParis,dateFacturation};
  if(typeof module==='object')module.exports=root.HCMissionFaits;
})(typeof window==='object'?window:globalThis);
