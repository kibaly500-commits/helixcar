/* États opérationnels des informations : indépendants du devis et du paiement. */
var _etatsInfosDemandes = Object.create(null), _etatsInfosGeneration = 0;
function _resumerInfosDemande(lignes, meta, confirme) {
  if (!Array.isArray(lignes) || !lignes.length) return [{cle:'indisponible',texte:'État non disponible',ton:'neutre'}];
  var n={manquantes:0,a_corriger:0,nouvelles:0,modifications:0,corrections:0};
  for (var l of lignes) {
    var m=meta[l.cle]||{};
    if(l.statut==='attendue')n.manquantes++;
    else if(l.statut==='a_corriger')n.a_corriger++;
    else if(l.statut==='transmise') {
      if(m.correction_recue)n.corrections++;
      else if(m.ancienne_valeur!=null && String(m.ancienne_valeur).trim()!=='')n.modifications++;
      else n.nouvelles++;
    } else if(!['fournie','validee'].includes(l.statut))return [{cle:'indisponible',texte:'État non disponible',ton:'neutre'}];
  }
  return _resumerCompteursInfosV349(n,confirme);
}
function _resumerCompteursInfosV349(n,confirme){
  var labels={corrections:['Corrections reçues · à vérifier','violet'],modifications:['Informations modifiées · à vérifier','violet'],nouvelles:['Informations reçues · à vérifier','bleu'],a_corriger:['Corrections demandées · attente client','orange'],manquantes:['Champs manquants · attente client','orange']};
  var resultat=Object.keys(labels).filter(k=>n[k]).map(k=>({cle:k,texte:labels[k][0]+' ('+n[k]+')',ton:labels[k][1]}));
  if(!resultat.length)resultat.push(confirme?{cle:'complet',texte:'Champs complets · confirmation client reçue',ton:'vert'}:{cle:'confirmation',texte:'Champs complets · confirmation client attendue',ton:'vert'});
  return resultat;
}
function _badgesInfosDemande(id) {
  var etats=_etatsInfosDemandes[String(id)]||[{cle:'chargement',texte:'Vérification…',ton:'neutre'}];
  return '<div class="hc-etats-infos">'+etats.map(e=>'<span class="hc-etat-info hc-etat-info--'+e.ton+'">'+_escapeHtml(e.texte)+'</span>').join('')+'</div>';
}
function _filtreInfosDemande(c,choix) {
  if(!choix)return true;
  var etats=_etatsInfosDemandes[String(c.id)]||[];
  return etats.some(e=>choix==='a_verifier'?['nouvelles','modifications','corrections'].includes(e.cle):choix==='attente_client'?['manquantes','a_corriger','confirmation'].includes(e.cle):e.cle===choix);
}
var _etatsInfosLecture = null, _etatsInfosRelancer = false;
function _chargerEtatsInformationsDemandes() {
  if (_etatsInfosLecture) { _etatsInfosRelancer = true; return _etatsInfosLecture; }
  _etatsInfosLecture = _lireEtatsInformationsDemandes().finally(function(){
    _etatsInfosLecture=null;
    if(_etatsInfosRelancer){_etatsInfosRelancer=false;_chargerEtatsInformationsDemandes();}
  });
  return _etatsInfosLecture;
}
async function _lireEtatsInformationsDemandes() {
  if(currentRole!=='admin'||!_sbAuthPret())return;
  const generation=++_etatsInfosGeneration,liste=(_demandesDevisListe||[]).slice(),actor=window._dernierAuthUserTraite,authGen=_hcAuthGeneration;
  const safe=()=>generation===_etatsInfosGeneration&&currentRole==='admin'&&actor===window._dernierAuthUserTraite&&authGen===_hcAuthGeneration;
  const indisponible=()=>[{cle:'indisponible',texte:'Chargement impossible · actualiser',ton:'neutre'}];
  for(let i=0;i<liste.length;i+=40){
    const groupes=[liste.slice(i,i+20),liste.slice(i+20,i+40)].filter(x=>x.length);
    const results=await Promise.all(groupes.map(async group=>{
      if(!safe())return [];
      try{
        const r=await sbAuth.rpc('hc_etats_infos_admin_v349',{p_clients:group.map(c=>c.id)});
        if(r.error||!Array.isArray(r.data))throw Error('Lecture indisponible');
        const byId=new Map(r.data.map(row=>[String(row.client_id),row]));
        return group.map(c=>{const row=byId.get(String(c.id));return [String(c.id),row?.disponible&&row.compteurs?_resumerCompteursInfosV349(row.compteurs,row.confirme):indisponible()];});
      }catch(e){return group.map(c=>[String(c.id),indisponible()]);}
    }));
    if(!safe())return;
    results.flat().forEach(([id,etat])=>{_etatsInfosDemandes[id]=etat;});
    filtrerDemandesDevis((document.getElementById('recherche-devis')||{}).value);
  }
}

var _actualisationDemandesEnCours=false;
async function _actualiserNouveautesDemandes(){
 var p=document.getElementById('page-admin-devis');
 if(!p||!p.classList.contains('active')||document.hidden||currentRole!=='admin'||_actualisationDemandesEnCours)return;
 _actualisationDemandesEnCours=true;try{await loadDemandesDevis(true);}finally{_actualisationDemandesEnCours=false;}
}
// Le rafraîchissement périodique est assuré par HCSync avec protection des saisies.
// Le retour sur l'onglet passe également par HCSync.
