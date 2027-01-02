/* Codes d’étape : repères de navigation, jamais des autorisations d’accès. */
(function(root){
  'use strict';
  const suffixes={depart:'DEP',arrivee:'ARR',restitution_depart:'RDEP',restitution_arrivee:'RARR'};
  function code(reference,phase){
    if(!suffixes[phase])throw new Error('Étape inconnue.');
    return String(reference||'').trim()+'/'+suffixes[phase];
  }
  function lireCode(value,phase){
    const texte=String(value||'').trim();
    const match=texte.match(/^(.*)\/(DEP|ARR|RDEP|RARR)$/i);
    const etape=match&&Object.keys(suffixes).find(k=>suffixes[k]===match[2].toUpperCase());
    if(phase&&!suffixes[phase])throw new Error('Étape inconnue.');
    if(etape&&phase&&etape!==phase)throw new Error('Ce code correspond à une autre étape de l’état des lieux.');
    const reference=(match?match[1]:texte).trim();
    if(!reference||reference.length>200||/[\/%*]/.test(reference))throw new Error('Code de mission invalide.');
    return {reference,phase:etape||phase||'depart'};
  }
  async function chercher(fetchRows,value,phase){
    const parsed=lireCode(value,phase);
    // Deux recherches séparées, sans filtre OR construit avec une saisie libre.
    const ref=parsed.reference.replace(/[\\_]/g,'\\$&');
    for(const champ of ['reference_courte','reference']){
      const rows=await fetchRows('missions?'+champ+'=ilike.'+encodeURIComponent(ref)+'&limit=2');
      if(rows&&rows.length>1)throw new Error('Référence ambiguë. Contactez HelixCar.');
      if(rows&&rows.length===1)return rows[0];
    }
    return null;
  }
  // Les dates de prise en charge sont des timestamps civils français,
  // sans fuseau dans la base. Comparer à l’heure de Paris, pas à celle du téléphone.
  function verrouDepart(date, maintenant=new Date()){
    const m=String(date||'').match(/^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$/);
    if(!m)return {autorise:false,message:'Date de prise en charge à préciser par HelixCar.'};
    const [,an,mois,jour,heure,minute,seconde='00']=m;
    const parties=Object.fromEntries(new Intl.DateTimeFormat('fr-FR',{
      timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',
      hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'
    }).formatToParts(maintenant).map(p=>[p.type,p.value]));
    const cible=an+mois+jour+heure+minute+seconde;
    const paris=parties.year+parties.month+parties.day+parties.hour+parties.minute+parties.second;
    return {autorise:paris>=cible,message:'État des lieux disponible le '+jour+'/'+mois+'/'+an+' à '+heure+':'+minute+' (heure de Paris).'};
  }
  // Même échéance que le tableau de bord : une mission non commencée et dépassée doit être replanifiée.
  function verrouDepartMission(mission, maintenant=new Date()){
    const debut=verrouDepart(mission?.date_prise_en_charge,maintenant);
    if(!debut.autorise)return debut;
    function civil(value,fin=false){
      const o=String(value||'').trim();
      if(/(?:Z|[+-]\d\d:\d\d)$/i.test(o)&&!Number.isNaN(new Date(o).valueOf()))return parisCivil(new Date(o));
      const m=o.match(/^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2})(?::(\d{2})(?:\.\d+)?)?)?$/);
      return m?m[1]+'T'+(m[2]?m[2]+':'+(m[3]||'00'):fin?'23:59:59':'00:00:00'):'';
    }
    function parisCivil(d){
      const p=Object.fromEntries(new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).formatToParts(d).map(x=>[x.type,x.value]));
      return p.year+'-'+p.month+'-'+p.day+'T'+p.hour+':'+p.minute+':'+p.second;
    }
    const fins=[civil(mission?.date_livraison,true),...(mission?.restitution?[civil(mission.date_restitution_depart,true),civil(mission.date_restitution_arrivee,true)]:[])].filter(Boolean).sort();
    const fin=fins.at(-1);
    if(fin&&fin<parisCivil(maintenant))return {autorise:false,message:'Créneau dépassé. Contactez HelixCar pour replanifier le départ. Votre brouillon est conservé.'};
    return debut;
  }
  const carburants=['Essence','Diesel','Hybride','Hybride rechargeable','Électrique','GPL','Autre'];
  // L'arrivée reprend le constat du même véhicule, pas la motorisation d'un retour distinct.
  function infosVehicule(mission,phase,precedent){
    const retour=phase==='restitution_depart'||phase==='restitution_arrivee';
    const valeur=retour?mission?.restit_motorisation:mission?.motorisation;
    const constat=phase==='arrivee'||phase==='restitution_arrivee'?precedent:null;
    const carburant=carburants.includes(constat?.carburant)?constat.carburant:carburants.includes(valeur)?valeur:'';
    const couleur=typeof constat?.couleur==='string'?constat.couleur.trim().slice(0,120):'';
    return {carburant,couleur};
  }
  root.HCDocumentsMission={code,lireCode,chercher,suffixes,verrouDepart,verrouDepartMission,infosVehicule};
  if(typeof module==='object')module.exports=root.HCDocumentsMission;
})(typeof window==='object'?window:globalThis);

