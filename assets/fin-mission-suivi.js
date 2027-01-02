/* Projection des pièces obligatoires : aucune écriture ni modification de statut. */
(function(root){
 'use strict';
 const categories={
   lettre_signee:'Lettre de voiture signée',
   lettre_restitution:'Lettre de voiture · restitution',
   attestation_prestation:'Attestation de prestation signée'
 };
 const finStatuts=['edl_termine','fini','terminee'];
 function eligible(m,classement){
   return !!m?.convoyeur_id&&!['annule','annulee'].includes(m.statut)&&(finStatuts.includes(m.statut)||
    (m.documents_fin_actifs===true&&['professionnel','nettoyage'].includes(m.type_mission)&&classement(m).documentsFin===true));
 }
 function attendu(m){
   if(m.type_mission==='convoyage'||!m.type_mission)
     return ['lettre_signee',...(m.restitution&&m.documents_fin_actifs===true&&m.statut!=='terminee'?['lettre_restitution']:[])];
   return m.documents_fin_actifs===true&&m.statut!=='terminee'&&['professionnel','nettoyage'].includes(m.type_mission)?['attestation_prestation']:[];
 }
 function classer(m,pieces,classement){
   if(!eligible(m,classement))return null;
   if(m.validee_paiement)return {cle:'valide',lignes:[]};
   if(!Array.isArray(pieces)||(m.documents_fin_actifs==null&&(m.restitution||['nettoyage','professionnel'].includes(m.type_mission))))return {cle:'indisponible',lignes:[]};
   const remplacees=new Set(pieces.map(p=>p.remplace_piece_id).filter(Boolean));
   const courantes=pieces.filter(p=>p.etat!=='remplace'&&!remplacees.has(p.id));
   const lignes=attendu(m).map(cat=>{
     const p=courantes.find(p=>p.categorie===cat);
     const label=cat==='lettre_signee'&&m.restitution?'Lettre de voiture · livraison':categories[cat];
     return {cat,label,etat:p?.etat||(cat==='lettre_signee'&&m.lettre_voiture_signee_url?'recu':'manquant')};
   });
   for(const p of courantes)if(p.obligatoire&&p.etat==='a_corriger'&&!lignes.some(l=>l.cat===p.categorie))
     lignes.push({cat:p.categorie,label:'Document obligatoire',etat:'a_corriger'});
   for(const d of (m._includeCustomFin?m._docsPerso||[]:[]).filter(d=>d.etat!=='annule'&&d.obligatoire)){lignes.push({cat:'personnalise-'+d.id,label:d.titre,etat:d.etat});}
   const cle=lignes.some(l=>l.etat==='a_corriger')?'corriger':lignes.some(l=>l.etat==='manquant')?'attente':'controler';
   return {cle,lignes};
 }
 const titres={admin:{attente:'Documents attendus',controler:'À contrôler',corriger:'Correction demandée',valide:'Mission validée',indisponible:'Suivi à actualiser'},convoyeur:{attente:'Document(s) à transmettre',controler:'En attente de validation HelixCar',corriger:'Correction demandée',valide:'Mission validée par HelixCar',indisponible:'Suivi à actualiser'}};
 const etats={manquant:'À transmettre',recu:'Reçu · à contrôler',valide:'Validé',a_corriger:'À corriger'};
 function libelle(s,role){return titres[role]?.[s?.cle]||'';}
 function html(s,role,esc){
   if(!s)return '';
   return '<div class="hc-fin-suivi" data-etat="'+esc(s.cle)+'"><strong>'+esc(libelle(s,role))+'</strong>'+ (s.lignes.length?'<ul>'+s.lignes.map(l=>'<li><span>'+esc(l.label)+'</span><b>'+esc(etats[l.etat]||'À vérifier')+'</b></li>').join('')+'</ul>':'')+(s.cle==='controler'&&role==='convoyeur'?'<small>Vous pourrez facturer après validation de votre mission.</small>':'')+'</div>';
 }
 async function charger(missions,fetchRows,classement){
   const candidats=(missions||[]).filter(m=>eligible(m,classement));
   const ids=[...new Set(candidats.filter(m=>!m.validee_paiement).map(m=>m.id).filter(id=>/^[\da-f-]{36}$/i.test(id)))];
   const parId=new Map(),echecs=new Set();
   for(let i=0;i<ids.length;i+=40){
     const lot=ids.slice(i,i+40);try{
       const rows=await fetchRows('pieces_mission?select=id,mission_id,categorie,etat,remplace_piece_id,obligatoire&mission_id=in.('+lot.join(',')+')');
       for(const id of lot)parId.set(id,[]);
       for(const p of rows||[])if(parId.has(p.mission_id))parId.get(p.mission_id).push(p);
     }catch{lot.forEach(id=>echecs.add(id));}
   }
   for(const m of candidats)m._suiviFin=classer(m,echecs.has(m.id)?null:parId.get(m.id),classement);
   return missions;
 }
 const api={eligible,attendu,classer,libelle,html,charger};root.HCFinMission=api;
 if(typeof module==='object')module.exports=api;
})(typeof window==='object'?window:globalThis);
