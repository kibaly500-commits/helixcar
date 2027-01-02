import {templates} from './catalogue.mjs';import {mailRules,planMail} from './route.mjs';import assert from 'node:assert/strict';
const details={'Dossier de pénalité':'PEN-2027-TEST','Montant de la pénalité':'1 500,00 €','Solde restant':'1 500,00 €','Échéancier':'5 mensualités de 300,00 €','Mode de règlement':'Prélèvement SEPA','Date prévue':'20 janvier 2027','Montant de l’échéance':'300,00 €','Montant reçu':'300,00 €','Montant retourné':'300,00 €','Numéro client':'CLI-TEST','Référence':'HC-TEST','Prestation':'Convoyage automobile','Client':'Camille','Montant TTC':'123,99 €','Validité':'15 janvier','Version':'2','Montant remboursé':'123,99 €','Activités':'Convoyage','Date et heure':'12 janvier à 8 h 30','Point de remise':'12 rue de l’Université, 93160 Noisy-le-Grand','Trajet':'Paris → Lyon','Document':'Attestation','Code parrainage':'HC0042','Avantage':'10 %','Points':'200','Palier':'Suivant','Type de mail':'Confirmation','Version du contrat':'v. recette','Date limite de désistement':'11 janvier 2027 à 8 h 30','Distance prévue':'463 km','Rendez-vous':'Récupération du véhicule','Rémunération prévue':'50,00 €','Indemnité d’annulation':'40,00 €','Pénalité appliquée':'50,00 €','Montant brut':'80,00 €','Montant imputé':'50,00 €','Montant net':'30,00 €','Solde restant':'0,00 €','Taux d’indemnité':'80 %','Mission d’origine':'HC-2027-ORIG'};
const roles={'Client':'client','Partenaire':'partenaire','HelixCar':'admin','Prospect ou client':'prospect','Titulaire du compte':'client','Client ou partenaire':'client','Partenaire éligible':'partenaire','Partenaire affecté':'partenaire','Client ou partenaire concerné':'partenaire','Auteur concerné':'client','Parrain':'parrain','Filleul':'filleul'};
let generic=0,special=0;
for(const t of templates){
 const proof=Object.fromEntries(mailRules[t.id].map(k=>[k,true]));
 const event={eventId:'synthetic-1',entityId:'fixture',reference:'HC-QA',recipientRole:roles[t.destinataire],recipient:'qa@example.invalid',proof,variables:{prenom:'Camille',nom:'Martin',moment:'demain',taux:'80 %',details,actionUrl:'https://example.invalid/fixture'}};
 const cfg={mode:'recipe',allowedRecipients:['qa@example.invalid'],allowedHosts:['example.invalid'],sender:'HelixCar Test <test@example.invalid>',enabledTemplates:[],exclusiveTemplates:[]};
 const m=planMail(t.id,event,cfg);assert(m.eventKey&&m.route);assert(!m.exclusiveTransport);
 if(m.route==='resend'){generic++;assert.deepEqual(m.payload.to,['qa@example.invalid']);assert(m.payload.subject.startsWith('[TEST]'));}else{special++;assert(m.payload===null);}
 for(const key of mailRules[t.id])assert.throws(()=>planMail(t.id,{...event,proof:{...proof,[key]:false}},cfg),/BUSINESS_GATE/);
 assert.throws(()=>planMail(t.id,{...event,recipient:'real@example.com'},cfg),/RECIPE_RECIPIENT_BLOCKED/);
 assert.throws(()=>planMail(t.id,event,{...cfg,mode:'production'}),/TEMPLATE_NOT_ENABLED/);
 assert.equal(planMail(t.id,event,cfg).eventKey,m.eventKey);
}
console.log('PASS '+templates.length+' scénarios, '+generic+' brouillons Resend, '+special+' procédures spécialisées, garde par événement, destinataire de test, activation réelle désactivée.');
