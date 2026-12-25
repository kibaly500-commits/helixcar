/* Délai opérationnel commun à toutes les nouvelles demandes. */
(function () {
  'use strict';
  function value(id) { return (document.getElementById(id) || {}).value || ''; }
  function paris(ms) {
    var parts=new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(new Date(ms));
    var p={};parts.forEach(function(x){p[x.type]=x.value;});
    return {date:p.year+'-'+p.month+'-'+p.day,minutes:Number(p.hour)*60+Number(p.minute)};
  }
  function mins(v) { var m=/^(\d{2}):(\d{2})$/.exec(v);return m ? +m[1]*60+(+m[2]) : null; }
  function hm(n) { return String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0'); }
  function dateId(id) {
    var m=/^(veh-\d+)-(pc|liv|restit)-(heure|cdeb|cfin)$/.exec(id);
    if(m)return m[1]+'-'+m[2]+'-date';
    if(/^veh-\d+-recup-heure$/.test(id))return 'stock-fin';
    var map={'stock-heure-entree':'stock-debut','stock-heure-sortie':'stock-fin','nett-creneau-debut':'nett-date','nett-creneau-fin':'nett-date',
      'pro-horaire-cdeb':'pro-date-debut','pro-horaire-cfin':'pro-date-fin',
      'client-heure-pc':'client-date-pc','client-heure-liv':'client-date-livraison','client-heure-restit':'client-date-restit'};
    m=/^client-(pc|liv|restit)-(cdeb|cfin)$/.exec(id);
    return map[id] || (m ? {pc:'client-date-pc',liv:'client-date-livraison',restit:'client-date-restit'}[m[1]] : null);
  }
  window._hcMinimumHoraireMission = function(id,now) {
    var date=value(dateId(id));if(!date)return 0;
    // Arrondi supérieur à la minute : 14:30:20 autorise 15:01, pas 15:00.
    var limit=paris(Math.ceil(((now===undefined?Date.now():now)+30*60000)/60000)*60000);
    return date < limit.date ? 1440 : date===limit.date ? limit.minutes : 0;
  };
  function message(min) { return min>=1440 ? 'Le délai minimum de 30 minutes impose de choisir une date ultérieure.' : 'Prévoyez au moins 30 minutes : horaire possible à partir de '+hm(min)+'.'; }
  // Une seule règle, partagée par la complétude silencieuse et la validation.
  function problemeDelai(id) {
    var el=document.getElementById(id);if(!el)return null;
    var n=mins(el.value),min=_hcMinimumHoraireMission(id);
    return n!==null && n<min ? {id:id,msg:message(min)} : null;
  }
  function check(id) {
    var el=document.getElementById(id);if(!el)return true;
    var pb=problemeDelai(id);
    if(pb){_showFieldError(id,pb.msg);el.dataset.hcDelaiError='1';return false;}
    if(el.dataset.hcDelaiError){_clearFieldError(id);delete el.dataset.hcDelaiError;}
    return true;
  }
  function starts() {
    var service=_typeServiceChoisi(),ids=[];
    if(service==='professionnel')return ['pro-horaire-cdeb'];
    if(service==='nettoyage')return ['nett-creneau-debut'];
    if(!['convoyage','stockage','convoyage_stockage'].includes(service))return ids;
    if(_avecStockage()){
      if(_acheminementStockage()==='depot_client')ids.push('stock-heure-entree');
      if(_sortieStockage()==='recuperation_client')ids.push('stock-heure-sortie');
    }
    var sc=_scenarioTrajet();
    for(var i=0;i<_nbVehicules();i++){
      ['pc','liv','restit'].forEach(function(p){
        var active=p==='pc'?sc.pc:p==='liv'?(sc.liv && _vehiculeLivraisonApresStockage(i)!==false):_vehiculeARestitutionSpecifique(i);
        if(active)ids.push('veh-'+i+'-'+p+(_typeHoraire(i,p)==='creneau'?'-cdeb':'-heure'));
      });
      if(_avecStockage() && _vehiculeLivraisonApresStockage(i)===false)ids.push('veh-'+i+'-recup-heure');
    }
    ['pc','liv','restit'].forEach(function(p){if(_operationApplicableGlobale(p))ids.push(_typeHoraireGlobal(p)==='creneau'?'client-'+p+'-cdeb':_idHeureGlobale(p));});
    return ids;
  }
  // La coche, le compteur et le bouton Valider ce véhicule doivent prendre
  // en compte le délai mobile, y compris si le formulaire est resté ouvert.
  var verifierHoraire=window._verifierHoraire;
  window._verifierHoraire=function(i,prefixe){
    var base=verifierHoraire.apply(this,arguments);
    if(base)return base;
    var id='veh-'+i+'-'+prefixe+(_typeHoraire(i,prefixe)==='creneau'?'-cdeb':'-heure');
    return problemeDelai(id);
  };
  function afficherProbleme(pb,depuisRecap){
    if(!pb)return;
    var el=document.getElementById(pb.id);
    // Le récapitulatif est déjà une étape atteinte : le retour au champ
    // n'est pas un saut de validation, mais permet réellement de le corriger.
    if(depuisRecap && el){
      var etape=el.closest('.form-step');
      if(etape && Number(etape.dataset.step)<_etapeClientVisible()){
        _naviguerVersEtape(Number(etape.dataset.step));
      }
    }
    var veh=/^veh-(\d+)-/.exec(pb.id);
    if(veh && _etapeClientVisible()===4){
      _ouvrirVehicule(Number(veh[1]));
      _showFieldError(pb.id,pb.msg);
      _majProgressionVehicules();
      _showGroupError('bloc-vehicules-multiples', 'Véhicule '+(Number(veh[1])+1)+' : '+pb.msg);
    }else{
      _showFieldError(pb.id,pb.msg);
    }
    var nav=document.getElementById('client-step-nav');
    if(nav){
      var note=document.getElementById('hc-delai-message');
      if(!note){note=document.createElement('p');note.id='hc-delai-message';note.setAttribute('role','alert');note.className='field-error-msg visible';note.style.cssText='display:block;color:#a52d41;font-weight:600;margin:12px 0';nav.before(note);}
      note.textContent=pb.msg;
    }
    if(el){try{el.scrollIntoView({block:'center',behavior:'smooth'});}catch(e){}}
  }
  function effacerMessageDelai(){
    var note=document.getElementById('hc-delai-message');if(note)note.remove();
  }
  window._hcVerifierDelaiMission = function(reveler,depuisRecap) {
    var premier=null;
    starts().forEach(function(id){
      var pb=problemeDelai(id);if(pb&&!premier)premier=pb;
      check(id);
    });
    if(!premier){effacerMessageDelai();return true;}
    if(reveler===true)afficherProbleme(premier,depuisRecap);
    return false;
  };
  var validate=window._validateClientStep;
  window._validateClientStep=function(n){
    var ok=validate.apply(this,arguments);
    var delai=n>=2?_hcVerifierDelaiMission(true):true;
    return ok&&delai;
  };
  var submit=window.submitClientForm;
  window.submitClientForm=function(){
    if(!_hcVerifierDelaiMission(true,true)){
      return;
    }
    return submit.apply(this,arguments);
  };
  document.addEventListener('change',function(e){
    if(e.target && (dateId(e.target.id) || e.target.type==='date')){
      _hcVerifierDelaiMission();
      if(_etapeClientVisible()===4 && _fichesVehiculesRequises())_majProgressionVehicules();
    }
  });
  // À temps écoulé, rafraîchir uniquement si la validité a changé.
  // Pas de reconstruction à chaque seconde, ni d'erreur intrusive au repos.
  var etatDelai='';
  setInterval(function(){
    if(!document.querySelector('#modal-client.open')||_etapeClientVisible()!==4||!_fichesVehiculesRequises()){etatDelai='';return;}
    var nouvelle=starts().map(function(id){return id+':'+!!problemeDelai(id);}).join('|');
    if(etatDelai!==nouvelle){etatDelai=nouvelle;_majProgressionVehicules();}
  },15000);
  var open=window._hpOuvrirPicker;
  window._hpOuvrirPicker=function(champ){
    var min=_hcMinimumHoraireMission(champ.id);
    if(min>=1440){_showFieldError(champ.id,message(min));return;}
    var ctx=_hpContexteChamp(champ.id);
    if(ctx.mode==='creneau' && _hcMinimumHoraireMission(ctx.idDebut)>1424){
      _showFieldError(ctx.idDebut,'Aucun créneau de 15 minutes ne respecte le délai de 30 minutes à cette date. Choisissez une date ultérieure.');return;
    }
    open.apply(this,arguments);
  };
  var render=window._hpRendreGroupeSimple;
  window._hpRendreGroupeSimple=function(id){
    var el=document.getElementById(id),min=_hcMinimumHoraireMission(id);
    if(el && !el.value && min>0 && min<1440){
      el.value=hm(Math.max(min,870));
      try{return render.apply(this,arguments);}finally{el.value='';}
    }
    return render.apply(this,arguments);
  };
  var adjust=window._hpAjuster;
  window._hpAjuster=function(id){
    adjust.apply(this,arguments);
    var el=document.getElementById(id),min=_hcMinimumHoraireMission(id);
    if(el && min<1440 && mins(el.value)<min){el.value=hm(min);_hpDeclencherEvenements(el);_hpRendrePicker();}
  };
  var confirm=window._hpValiderPicker;
  window._hpValiderPicker=function(){
    if(_hpContexteActif){
      var id=_hpContexteActif.idDebut||_hpContexteActif.idSimple;
      var el=document.getElementById(id),min=_hcMinimumHoraireMission(id);
      if(min>=1440){_showFieldError(id,message(min));return;}
      if(_hpContexteActif.mode==='creneau' && min>1424){
        _showFieldError(id,'Choisissez une date ultérieure pour conserver le délai de 30 minutes et un créneau de 15 minutes.');return;
      }
      if(el && !el.value){var proposed=Math.max(min,870);_hpEcrireHeure(id,Math.floor(proposed/60),proposed%60);}
      if(!check(id)){
        var title=document.getElementById('hp-titre');if(title)title.textContent=message(_hcMinimumHoraireMission(id));return;
      }
    }
    confirm.apply(this,arguments);
  };
})();
