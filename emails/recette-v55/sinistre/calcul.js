/* Barème de démonstration non contractuel. Jamais de dette ou prélèvement réel. */
(function(root,factory){const v=factory();if(typeof module==='object'&&module.exports)module.exports=v;else root.Sinistre=v;})(this,()=>{
 const rates={partenaire:100,partagee:75,sans_faute:50,tiers:0,preexistant:0};
 const money=x=>Number.isSafeInteger(x)&&x>=0;
 function calc(x){
  if(!Object.hasOwn(rates,x.responsabilite))return {etat:'À examiner : responsabilité à établir'};
  if(!['glace','carrosserie','jante','pneu','cle','accident','autre'].includes(x.type))return {etat:'À examiner : catégorie inconnue'};
  if(!money(x.cout)||!money(x.remboursement)||x.remboursement>x.cout)return {etat:'Coût ou prise en charge invalide'};
  if(x.responsabilite==='preexistant'||x.responsabilite==='tiers')return {etat:'Aucune somme à réclamer au partenaire dans ce scénario',base:0,taux:0,part:0,reste:x.cout-x.remboursement,eligible:false};
  if(!['couvert','exclu'].includes(x.couverture))return {etat:'À examiner : couverture non vérifiée'};
  const reste=x.cout-x.remboursement;
  if(x.couverture==='couvert'&&!money(x.franchise))return {etat:'À examiner : franchise non renseignée'};
  // Le montant couvert ne doit pas dépasser le reste après indemnisation/recours.
  // Une insuffisance indépendante de la franchise reste à examiner hors calcul standard.
  const base=x.couverture==='couvert'?Math.min(reste,x.franchise):reste;
  if(x.couverture==='couvert'&&reste>x.franchise)return {etat:'À examiner : reste supérieur à la franchise ; vérifier plafonds et exclusions',reste};
  const taux=rates[x.responsabilite],part=Math.round(base*taux/100);
  return {etat:x.preuves&&x.regle&&x.assurance?'Calcul de recette prêt pour examen':'Estimation de recette — preuves et conditions à vérifier',base,taux,part,reste,autres:reste-part,eligible:!!(x.preuves&&x.regle&&x.assurance&&part>0)};
 }
 return {calc,rates};
});
