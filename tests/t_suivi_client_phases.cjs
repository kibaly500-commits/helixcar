const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),acorn=require('acorn'),walk=require('acorn-walk');
const scripts=[...fs.readFileSync('dashboard.html','utf8').matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/g)].map(m=>m[1]).join('\n');
const ast=acorn.parse(scripts,{ecmaVersion:'latest'});
const c={_estRestante:l=>['manquante','a_corriger'].includes(l.statut),missionSurPlace:m=>['nettoyage','professionnel'].includes(m.type_mission),statutIntervention:()=>({texte:'À venir'})};vm.createContext(c);
walk.simple(ast,{FunctionDeclaration(n){if(['_phaseMissionClient','_presentationDemandeClient'].includes(n.id.name))vm.runInContext(scripts.slice(n.start,n.end),c);}});
const d={id:'d',statut:'accepte'},dv={statut:'accepte',paiement_statut:'paye'};
const mission=(statut,client_id='d')=>({statut,client_id,type_mission:'convoyage'});
const presentation=(missions,lignes=[],devis=dv,demande=d)=>c._presentationDemandeClient(demande,devis,lignes,false,false,missions);
for(const [statut,texte,groupe] of [['brouillon','En préparation','preparation'],['en_attente','En préparation','preparation'],['acceptee','Planifiée','planifiee'],['en_cours','En cours','en-cours'],['restitution_requise','En cours','en-cours'],['restitution_en_cours','En cours','en-cours'],['edl_termine','Livrée · documents en cours','verification-prestation'],['fini','En cours de vérification','verification-prestation'],['terminee','Terminée','cloture'],['annulee','Annulée','preparation']]){
 assert.equal(c._phaseMissionClient(mission(statut)),texte,statut);
 assert.equal(presentation([mission(statut)]).groupe,groupe,statut);
}
assert.equal(presentation([mission('acceptee','autre')]).groupe,'preparation');
assert.equal(presentation([mission('acceptee')],[{statut:'manquante'}]).action,'completer');
assert.equal(presentation([mission('acceptee')],[],{statut:'accepte',paiement_statut:'pending'}).groupe,'devis');
assert.equal(presentation([mission('terminee'),mission('acceptee')]).groupe,'planifiee');
assert.equal(presentation([mission('acceptee'),mission('en_attente')]).groupe,'preparation');
assert.equal(presentation([mission('acceptee'),mission('en_cours')]).groupe,'en-cours');
assert.equal(presentation([mission('terminee'),mission('edl_termine')]).groupe,'verification-prestation');
assert.equal(presentation([mission('terminee')],[],dv,{...d,prestation_depassee:true}).groupe,'cloture');
console.log('PASS phases client réelles, demandes multi-missions et contrôles paiement/informations');
