/* Recette locale uniquement. Aucun système réel de dette, facturation ou paiement. */
(function(root,factory){if(typeof module==='object'&&module.exports)module.exports=factory();else root.Recouvrement=factory();})(this,()=> {
const DAY=86400000;
function cents(v){if(!Number.isSafeInteger(v)||v<=0)throw Error('Montant en centimes invalide');return v}
function need(condition,message){if(!condition)throw Error(message)}
class Dossier{
 constructor(){this.etat='brouillon';this.montant=0;this.preuve='';this.motif='';this.clause='';this.mandat='non signé';this.mandatPerimetre=false;this.accord=false;this.delai=14;this.calendrier=[];this.reglements=[];this.trace=[];this.partner='actif';this.legal=false;this.clock='2027-01-01T10:00:00Z';this.echeancierAccepte=false;this.revision=false;this.reconciliation=false;}
 journal(action){this.trace.push({action,date:this.clock});}
 proposer({montant,base,motif,preuve,clause}){
   need(this.etat==='brouillon','Une décision existe déjà');cents(montant);cents(base);
   need(montant===base,'Montant du scénario non conforme au barème de la clause');need(motif.trim()&&preuve.trim()&&clause.trim(),'Motif, preuve et clause applicables requis');
   this.montant=montant;this.motif=motif;this.preuve=preuve;this.clause=clause;this.etat='notifiée – en attente de validation';this.journal('Décision simulée; notification à prévoir, aucun débit');
 }
 get solde(){return this.montant-this.reglements.filter(e=>e.etat==='confirmé').reduce((n,r)=>n+r.montant,0)}
 get reserve(){return this.reglements.filter(e=>e.etat==='réservé').reduce((n,r)=>n+r.montant,0)}
 get disponible(){return Math.max(0,this.solde-this.reserve)}
 valider({clauseVerifiee,exigible,delaiRecoursEcoule,nonContestee}){need(this.etat==='notifiée – en attente de validation','Décision non validable');need(clauseVerifiee&&exigible&&delaiRecoursEcoule&&nonContestee,'Validation de toutes les conditions nécessaire');this.legal=true;this.etat='validée en recette';this.journal('Dette fictive validée, aucun effet réel')}
 contester(){need(this.montant>0,'Aucun dossier');this.etat='contestée';this.legal=false;for(const e of this.reglements)if(e.etat==='réservé')e.bloque=true;this.journal('Contestation – nouvelles opérations et relances automatiques bloquées')}
 setMandat(etat,verifie=false){need(['non signé','signé fictif','révoqué'].includes(etat),'Mandat invalide');if(this.mandat==='révoqué'&&etat==='signé fictif')throw Error('Nouveau mandat distinct à obtenir et vérifier');this.mandat=etat;this.mandatPerimetre=etat==='signé fictif'&&verifie;if(etat==='révoqué'){for(const e of this.reglements)if(e.etat==='réservé'&&e.voie==='sepa')e.bloque=true;this.journal('Mandat révoqué – prélèvements et nouvelles retenues bloqués')}else this.journal('Statut de mandat fictif : '+etat)}
 planifier(n,premiereDate){
  need(this.legal&&this.etat!=='contestée','Dette à valider avant échéancier');need(!this.echeancierAccepte,'Nouvelle négociation requise après accord');need(n>=1&&n<=12&&Number.isInteger(n),'Nombre invalide');
  const date=new Date(premiereDate+'T10:00:00Z');need(Number.isFinite(+date),'Date invalide');
  const m=Math.floor(this.solde/n),rest=this.solde-m*n;
  need(m>0,'Montant trop petit');
  this.calendrier=Array.from({length:n},(_,i)=>{const d=new Date(date);let month=d.getUTCMonth()+i; d.setUTCDate(1);d.setUTCMonth(month);const last=new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,0)).getUTCDate();d.setUTCDate(Math.min(date.getUTCDate(),last));return{id:'E'+(i+1),date:d.toISOString(),montant:m+(i===n-1?rest:0),etat:'à convenir',annonce:null}});
  this.journal('Échéancier préparé');
 }
 personnaliser(lignes){
  need(this.legal&&!this.echeancierAccepte&&this.calendrier.length===lignes.length,'Modification possible seulement avant accord');
  let total=0,last=+new Date(this.clock);
  const items=lignes.map((l,i)=>{cents(l.montant);const date=new Date(l.date+'T10:00:00Z');need(+date>last,'Dates futures et strictement croissantes requises');last=+date;total+=l.montant;return{...this.calendrier[i],date:date.toISOString(),montant:l.montant};});
  need(total===this.solde,'Le total de l’échéancier doit être égal au solde');this.calendrier=items;this.journal('Dates et montants personnalisés en brouillon');
 }
 accepterPlan(){need(this.calendrier.length&&this.legal,'Échéancier indisponible');need(!this.echeancierAccepte,'Échéancier déjà accepté');this.echeancierAccepte=true;this.calendrier.forEach(e=>e.etat='acceptée');this.journal('Accord fictif sur les échéances')}
 annonce(id,jour){const e=this.calendrier.find(e=>e.id===id);need(e&&e.etat==='acceptée'&&!e.annonce,'Échéance non annonçable');need(this.legal&&this.echeancierAccepte&&this.mandat==='signé fictif'&&this.mandatPerimetre&&!this.revision,'Mandat et accord à vérifier');const date=new Date(jour+'T10:00:00Z');need(+new Date(e.date)-+date>=this.delai*DAY,'Préavis de 14 jours calendaires minimum dans cet exemple');e.annonce=date.toISOString();e.etat='annoncée';this.journal('Préavis SEPA fictif : '+id)}
 reserver({id,voie,montant,echeance,brut}){
  cents(montant);
  const old=this.reglements.find(r=>r.id===id);if(old){need(old.voie===voie&&old.montant===montant&&old.echeance===echeance&&old.brut===brut,'Conflit de rejeu');return old}
  need(['sepa','virement','deduction'].includes(voie),'Voie inconnue');
  need(this.legal&&this.etat!=='contestée'&&!this.reconciliation,'Recouvrement bloqué : dossier en attente, contesté ou retour de fonds à examiner');
  need(montant<=this.disponible,'Montant déjà réservé ou supérieur au solde');
  if(voie==='deduction'){need(this.mandat!=='révoqué','Retenue automatique suspendue : mandat révoqué');cents(brut);need(montant<=brut,'Déduction supérieure au règlement disponible')}
  if(voie==='sepa'){const e=this.calendrier.find(x=>x.id===echeance);need(this.mandat==='signé fictif'&&this.mandatPerimetre&&this.echeancierAccepte&&!this.revision,'Mandat/échéancier à vérifier');need(e&&e.etat==='annoncée'&&e.annonce&&e.montant===montant,'Échéance annoncée du même montant requise');need(+new Date(this.clock)>=+new Date(e.date),'Date d’échéance non atteinte');need(!this.reglements.some(r=>r.echeance===echeance&&['réservé','confirmé'].includes(r.etat)),'Échéance déjà réservée ou payée');}
  const r={id,voie,montant,echeance,brut,etat:'réservé',bloque:false};this.reglements.push(r);this.journal('Réservation fictive '+voie);return r
 }
 terminer(id,ok){const r=this.reglements.find(e=>e.id===id);need(r,'Opération inconnue');if(['confirmé','échec'].includes(r.etat)){need(r.etat===(ok?'confirmé':'échec'),'Résultat contradictoire à examiner');return r}
  if(ok){need(!r.bloque&&this.legal&&this.etat!=='contestée','Opération suspendue : contrôler auprès du prestataire avant rapprochement');r.etat='confirmé';}
  else r.etat='échec';
  if(r.voie==='sepa'){const e=this.calendrier.find(e=>e.id===r.echeance);e.etat=ok?'réglée':'échec – à examiner'}
  this.journal(ok?'Règlement confirmé (fictif)':'Échec – aucune baisse du solde');this.ajuste();return r;
 }
 ajuste(){
   // Le total de toutes les échéances restantes doit être <= solde. Les échéances
   // annoncées/acceptées sont gelées : modification proposée, jamais écrasée.
   let restant=this.solde;
   for(const e of this.calendrier){if(['réglée','annulée'].includes(e.etat))continue;if(e.etat.startsWith('échec')||e.etat.startsWith('retour'))continue;if(e.montant<=restant){restant-=e.montant;continue}
     const cible=Math.max(0,restant);restant=0;
     if(e.annonce||this.echeancierAccepte){e.cible=cible;e.etat='révision requise';this.revision=true;}
     else {e.montant=cible;if(!cible)e.etat='annulée';}
   }
   if(this.solde===0)this.journal('Solde nul : aucun nouveau recouvrement');
 }
 accordRevisionFictif(){
   need(this.revision&&this.legal&&this.etat!=='contestée','Révision non autorisée');need(this.reserve===0,'Opération réservée à rapprocher avant nouvel accord');
   for(const e of this.calendrier){if(e.etat==='révision requise'){e.ancienneAnnonce=e.annonce;e.ancienMontant=e.montant;e.annonce=null;e.montant=e.cible;delete e.cible;e.etat=e.montant?'acceptée':'annulée';}}
   this.revision=false;this.journal('Nouvel accord fictif – préavis à renouveler pour toute échéance modifiée');
 }
 retourConfirme(id){
   const r=this.reglements.find(e=>e.id===id);need(r,'Opération inconnue');
   if(r.etat==='retourné/remboursé')return r;
   need(r.etat==='confirmé','Retour à rapprocher du règlement initial confirmé');
   r.etat='retourné/remboursé';this.reconciliation=true;
   if(r.voie==='sepa'){const e=this.calendrier.find(e=>e.id===r.echeance);e.etat='retour de fonds – à examiner';}
   this.journal('Retour de fonds confirmé – solde reconstitué, aucune relance automatique');return r;
 }
 depart(){this.partner='quitté';this.journal('Partenaire parti – dossier conservé, recouvrement amiable à traiter');}
 export(){return{reference:'HC-2027-RECETTE',partenaire:'PART-FICTIF',etat:this.etat,solde:this.solde,calendrier:this.calendrier.map(e=>({...e})),reglements:this.reglements.map(r=>({...r})),trace:[...this.trace],motif:this.motif,clause:this.clause,preuve:'référence interne confidentielle, non exportée'};}
}
return{Dossier};
});
