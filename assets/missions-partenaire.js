/* Classement de présentation uniquement. Aucun statut ni paiement n'est modifié. */
(function(root){
  'use strict';
  const TERMINEES=new Set(['terminee','annulee','annule']);
  const ACTIFS=new Set(['en_attente','proposee','acceptee','en_cours','restitution_requise','restitution_en_cours','edl_termine','fini',...TERMINEES]);
  const SUR_PLACE=new Set(['nettoyage','professionnel']);
  function paris(date=new Date()){
    const p=Object.fromEntries(new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).formatToParts(date).map(x=>[x.type,x.value]));
    return p.year+'-'+p.month+'-'+p.day+'T'+p.hour+':'+p.minute+':'+p.second;
  }
  function heureCivil(date,fin=false){
    const value=String(date||'').trim();
    if(/(?:Z|[+-]\d\d:\d\d)$/i.test(value)&&!Number.isNaN(new Date(value).valueOf()))return paris(new Date(value));
    const m=value.match(/^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2})(?::(\d{2})(?:\.\d+)?)?)?$/);
    if(!m)return '';
    const [_,jour,heure,seconde]=m;
    return jour+'T'+(heure?heure+':'+(seconde||'00'):fin?'23:59:59':'00:00:00');
  }
  function heureIntervention(raw,defaut){
    const h=String(raw||'').match(/^\d{2}:\d{2}(?::\d{2})?/);
    return h ? (h[0].length===5?h[0]+':00':h[0]) : defaut;
  }
  function jourSuivant(jour){
    const d=new Date(jour+'T00:00:00Z');
    if(Number.isNaN(d.valueOf()))return jour;
    d.setUTCDate(d.getUTCDate()+1);return d.toISOString().slice(0,10);
  }
  function creneaux(m){
    if(SUR_PLACE.has(m.type_mission)){
      const debutJour=heureCivil(m.date_intervention).slice(0,10);
      let finJour=heureCivil(m.date_fin_intervention||m.date_intervention).slice(0,10);
      const heures=String(m.heure_intervention||'').match(/\d{2}:\d{2}/g)||[];
      const debutHeure=heureIntervention(m.heure_debut_intervention||heures[0],'00:00:00');
      const finHeure=heureIntervention(m.heure_fin_intervention||heures[1],'23:59:59');
      if(debutJour&&finJour===debutJour&&finHeure<=debutHeure)finJour=jourSuivant(finJour);
      return {debut:debutJour?debutJour+'T'+debutHeure:'',fin:finJour?finJour+'T'+finHeure:''};
    }
    const depart=heureCivil(m.date_prise_en_charge);
    // Une restitution prolonge la mission : retenir la dernière échéance réelle.
    const fins=[heureCivil(m.date_livraison,true),...(m.restitution?[heureCivil(m.date_restitution_depart,true),heureCivil(m.date_restitution_arrivee,true)]:[])].filter(Boolean).sort();
    return {debut:depart,fin:fins.at(-1)||''};
  }
  function classement(m,maintenant=new Date()){
    const t=paris(maintenant), {debut,fin}=creneaux(m);
    const expire=!!fin&&fin<t;
    const annulee=m.statut==='annulee'||m.statut==='annule';
    if(TERMINEES.has(m.statut))return {rubrique:'historique',regul:false,expire,texte:annulee?'Annulée':'Terminée',debut,fin};
    const surPlace=SUR_PLACE.has(m.type_mission);
    const confirme=m.statut==='fini';
    if(m.documents_fin_actifs!==false&&m.statut==='edl_termine')return {rubrique:'historique',regul:true,expire,texte:m.restitution?'Mission effectuée · deux lettres à transmettre':'Mission effectuée · lettre à transmettre',debut,fin,documentsFin:true};
    if(m.documents_fin_actifs!==false&&surPlace&&['acceptee','en_cours'].includes(m.statut)&&fin&&fin<=t)return {rubrique:'historique',regul:true,expire,texte:'Fin de prestation · attestation à transmettre',debut,fin,documentsFin:true};
    let texte;
    if(confirme)texte='En attente de validation HelixCar';
    else if(m.statut==='edl_termine')texte='Lettre de voiture à transmettre';
    else if(m.statut==='en_cours')texte='En cours';
    else if(m.statut==='restitution_requise')texte='Restitution à effectuer';
    else if(m.statut==='restitution_en_cours')texte='Restitution en cours';
    else if(m.statut==='en_attente'||m.statut==='proposee')texte='Sélectionnée · à confirmer';
    else if(!debut)texte='Date à préciser';
    else if(debut>t)texte='Planifiée';
    else if(surPlace)texte='Créneau en cours';
    else texte='À démarrer';
    if(expire||confirme)return {rubrique:'historique',regul:expire,expire,texte,debut,fin};
    const enCours=['en_cours','restitution_requise','restitution_en_cours','edl_termine'].includes(m.statut)||
      (surPlace&&m.statut==='acceptee'&&!!debut&&debut<=t);
    return {rubrique:enCours?'en_cours':'a_venir',regul:false,expire,texte,debut,fin};
  }
  function partition(rows,partenaire,maintenant=new Date()){
    const result={a_venir:[],en_cours:[],historique:[],regul:0,actives:0};
    for(const m of rows||[]){
      if(!m||!ACTIFS.has(m.statut)||(m.convoyeur_id!==partenaire&&m.partenaire_retenu!==true))continue;
      const etat=classement(m,maintenant);
      result[etat.rubrique].push({m,etat});
      if(etat.regul)result.regul++;
    }
    // Rendez-vous les plus proches d'abord, historique récent en tête et anomalies prioritaires.
    const asc=(a,b,key)=>(a.etat[key]||'9999').localeCompare(b.etat[key]||'9999');
    result.a_venir.sort((a,b)=>asc(a,b,'debut'));
    result.en_cours.sort((a,b)=>asc(a,b,'fin'));
    result.historique.sort((a,b)=>Number(b.etat.regul)-Number(a.etat.regul)||(b.etat.fin||b.etat.debut||'').localeCompare(a.etat.fin||a.etat.debut||''));
    result.actives=result.a_venir.length+result.en_cours.length;
    return result;
  }
  function format(date,fin=false){
    const d=heureCivil(date,fin);
    if(!d)return 'À préciser';
    const [an,mois,jour]=d.slice(0,10).split('-');
    const original=String(date||'').trim();
    return jour+'/'+mois+'/'+an+(original.length>10?' à '+d.slice(11,16):'');
  }
  root.HCPartenaireMissions={paris,heureCivil,creneaux,classement,partition,format};
  if(typeof module==='object')module.exports=root.HCPartenaireMissions;
})(typeof window==='object'?window:globalThis);
