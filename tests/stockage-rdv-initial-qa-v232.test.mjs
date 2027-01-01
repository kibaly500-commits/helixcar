// V232 : tests du rendu pur (fixtures synthétiques, aucune requête réseau).
import assert from 'node:assert/strict';
import { renderInitialStockageQa as render } from '../supabase/functions/_shared/stockage-rdv-initial-qa-v232.mjs';
const b={reference:'DEV-2030-9999',prenom:'Camille Exemple',vehicleCount:2,depotClient:true,recuperationClient:true,dateDepot:'2030-03-20',heureDepot:'14:30',dateRecuperation:'2030-03-24',heureRecuperation:'15:30',recette:true,email:'helixcarpro+qa-exemple@gmail.com'};
let n=0;
function ck(c,m){assert.ok(c,m);n++}
function fail(p,msg){assert.throws(()=>render({...b,...p}),{message:msg});n++}
const two=render(b);
ck(two.text.includes('2 véhicules'),'lot');
ck(two.text.includes('Dépôt de vos 2 véhicules : le 20/03/2030 à 14:30'),'dépôt');
ck(two.text.includes('Récupération de vos 2 véhicules : le 24/03/2030 à 15:30'),'sortie');
ck(!two.text.includes('Camille Exemple'),'nom non transmis');
ck(two.text.includes('Bonjour Camille,'),'prénom');
ck(two.text.includes('Ne vous déplacez pas avant validation'),'validation préalable');
ck(two.url.endsWith('connexion=1&stockage_devis=DEV-2030-9999'),'lien');
ck(two.html.includes('connexion=1&amp;stockage_devis=DEV-2030-9999'),'lien HTML');
ck(two.html.includes('width=device-width'),'meta mobile');
ck(!two.text.includes('VIN'),'VIN absent');
ck(two.subject.startsWith('[TEST HELIXCAR]'),'spécimen');
ck(two.text.includes('lieu de stockage est distinct'),'lieu');
ck(two.html.includes('Voir mon dossier de stockage'),'CTA');
const one=render({...b,vehicleCount:1});
ck(one.text.includes('Dépôt de votre véhicule'),'mono');
ck(!one.text.includes('vos 1 véhicules'),'accord');
for(const [dep,ret] of [[true,false],[false,true]]){
 const x=render({...b,depotClient:dep,recuperationClient:ret,dateDepot:dep?b.dateDepot:null,heureDepot:dep?b.heureDepot:null,dateRecuperation:ret?b.dateRecuperation:null,heureRecuperation:ret?b.heureRecuperation:null});
 ck(x.text.includes('Dépôt de vos')===dep,'mode dépôt');
 ck(x.text.includes('Récupération de vos')===ret,'mode récupération');
}
for(const [p,e] of [
 [{recette:false},'UNSAFE_CONTEXT'],[{email:'client@example.com'},'UNSAFE_CONTEXT'],
 [{vehicleCount:0},'UNSAFE_CONTEXT'],[{vehicleCount:1.5},'UNSAFE_CONTEXT'],
 [{reference:'DEV-2030-9999\nBcc:'},'UNSAFE_CONTEXT'],[{depotClient:false,recuperationClient:false},'UNSAFE_CONTEXT'],
 [{dateDepot:'2030-02-31'},'UNSAFE_APPOINTMENT'],[{heureDepot:'29:00'},'UNSAFE_APPOINTMENT'],
 [{dateRecuperation:'2030-03-19'},'UNSAFE_ORDER']
])fail(p,e);
const escaped=render({...b,prenom:'<script>alert'});
ck(!escaped.html.includes('<script>'),'échappement');
ck(escaped.html.includes('&lt;script&gt;'),'échappement vérifié');
console.log(n+' assertions V232 OK');
