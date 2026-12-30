const {calc}=require('./calcul.js'),a=require('assert/strict');
const t={type:'glace',responsabilite:'sans_faute',cout:300000,remboursement:0,couverture:'exclu',franchise:200000,preuves:false,regle:false,assurance:false};
a.equal(calc(t).part,150000);a.equal(calc(t).eligible,false);a.equal(calc({...t,preuves:true,regle:true,assurance:true}).eligible,true);a.equal(calc({...t,remboursement:60000}).part,120000);
a.equal(calc({...t,responsabilite:'tiers'}).part,0);a.equal(calc({...t,responsabilite:'preexistant'}).part,0);
a.equal(calc({...t,type:'jante',responsabilite:'partenaire',cout:40000}).part,40000);
a.equal(calc({...t,cout:120000,responsabilite:'partagee',couverture:'couvert'}).part,90000);
a.equal(calc({...t,responsabilite:'inconnue'}).part,undefined);a.equal(calc({...t,couverture:'inconnue'}).part,undefined);a.equal(calc({...t,couverture:'couvert',remboursement:0}).part,undefined);a.equal(calc({...t,remboursement:400000}).part,undefined);
console.log('PASS : gravillon 1500 €, remboursement déduit, tiers/préexistant 0, jante 400, partage 900, assurance et preuve bloquantes, plafond.');
