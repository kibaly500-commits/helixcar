const vm=require('node:vm'),fs=require('fs'),assert=require('node:assert/strict');
const source=fs.readFileSync(__dirname+'/../assets/hc-stockage-prolongation-v1.js','utf8');
const pure=require('../assets/hc-stockage-prolongation-v1.js');let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++};
eq(pure.requestValid('2027-01-22','15:00','2027-01-21'),true);eq(pure.requestValid('2027-01-21','15:00','2027-01-21'),false);eq(pure.requestValid('2027-01-22','25:00','2027-01-21'),false);eq(pure.cents('36,50'),3650);eq(pure.cents('-10'),null);
class El{
 constructor(tag){this.tagName=tag.toUpperCase();this.children=[];this.dataset={};this.style={};this.attrs={};this.handlers={};this.value='';this._text='';this.disabled=false;this.isConnected=true;}
 set textContent(v){this._text=String(v);this.children=[];}get textContent(){return this._text+this.children.map(x=>typeof x==='string'?x:x.textContent).join('');}
 append(...v){v.forEach(x=>{if(typeof x==='object'){x.parent=this;x.isConnected=this.isConnected;}this.children.push(x)})}prepend(...v){v.reverse().forEach(x=>{x.parent=this;this.children.unshift(x)})}
 replaceChildren(...v){this.children=[];this._text='';this.append(...v)}remove(){this.isConnected=false;if(this.parent)this.parent.children=this.parent.children.filter(x=>x!==this);}
 setAttribute(k,v){this.attrs[k]=v;}addEventListener(k,v){this.handlers[k]=v;}
 all(){return [this,...this.children.flatMap(x=>typeof x==='object'?x.all():[])]}
 matches(q){if(q.startsWith('#'))return this.id===q.slice(1);const m=q.match(/^([a-z]*)\[data-([\w-]+)\]$/);if(m)return(!m[1]||this.tagName===m[1].toUpperCase())&&Object.hasOwn(this.dataset,m[2].replace(/-([a-z])/g,(_,x)=>x.toUpperCase()));return this.tagName===q.toUpperCase()}
 querySelectorAll(q){return this.all().slice(1).filter(x=>q.split(',').some(t=>x.matches(t)))}querySelector(q){return this.querySelectorAll(q)[0]||null;}
}
const root=new El('root'),zone=new El('div'),card=new El('article'),home=new El('div'),fiche=new El('div');home.id='page-admin-dashboard';fiche.id='fiche-demande-corps';card.dataset.demande='c';zone.append(card);root.append(zone,home,fiche);
const requests=[],offers=[],calls=[];let scoped=true,role='client';
const context={window:{addEventListener(){}},document:{createElement:t=>new El(t),getElementById:id=>root.all().find(x=>x.id===id)||null,querySelectorAll:q=>root.querySelectorAll(q)},get currentRole(){return role},_ficheDemandeActive:null,ouvrirFicheDemande:async id=>{context._ficheDemandeActive=id;},sbAuth:{rpc:async(name,args={})=>{
 calls.push({name,args});let r;
 if(name.endsWith('_lire_v1'))r=scoped?{code:'OK',scope_ouvert:true,client_id:'c',empreinte:'fp',date_fin:'2027-01-21',heure_fin:'14:30',historique:offers}:{code:'HORS_SCOPE'};
 else if(name.endsWith('_demandes_lire_v2'))r={code:scoped?'OK':'HORS_SCOPE',demandes:requests};
 else if(name.endsWith('_boite_admin_v2'))r=requests.filter(r=>r.etat==='en_attente').map(r=>({...r,client_id:'c',reference:'HC-QA'}));
 else if(name.endsWith('_demander_v2')){requests.push({id:'r'+(requests.length+1),etat:'en_attente',date_initiale:'2027-01-21',heure_initiale:'14:30',date_souhaitee:args.p_date,heure_souhaitee:args.p_heure,traitable:true,refusable:true});r={code:'DEMANDE_ENREGISTREE'}}
 else if(name.endsWith('_refuser_demande_v2')){const q=requests.find(x=>x.id===args.p_id);q.etat='refusee_admin';q.motif_refus=args.p_motif;r={code:'DEMANDE_REFUSEE'}}
 else if(name.endsWith('_proposer_demande_v2')){const q=requests.find(x=>x.id===args.p_id);q.etat='proposee';offers.push({id:'p1',etat:'proposee',date_apres:args.p_date,heure_apres:args.p_heure,montant_centimes:args.p_montant_centimes,texte:'Aucun changement avant accord'});r={code:'PROPOSEE'}}
 else throw Error(name);return {data:r,error:null};}},Intl,console};
vm.runInNewContext(source,context);const api=context.window.HCStockageProlongation;const button=(within,label)=>within.all().find(x=>x.tagName==='BUTTON'&&x.textContent===label);const input=(within,label)=>within.all().find(x=>x.tagName==='LABEL'&&x.textContent.startsWith(label))?.children.find(x=>x.tagName==='INPUT'||x.tagName==='TEXTAREA');
async function click(b){assert.ok(b);await b.handlers.click();await new Promise(setImmediate);}
async function main(){
 scoped=false;await api.client([{id:'c',type_service:'stockage'}],zone);eq(card.querySelector('[data-hc-stockage-prolongation]'),null);
 scoped=true;await api.client([{id:'c',type_service:'stockage'}],zone);let area=card.querySelector('[data-hc-stockage-prolongation]');eq(!!area,true);eq(area.textContent.includes('La réservation initiale reste valable'),true);eq(!!button(area,'Transmettre ma demande'),true);
 let date=input(area,'Nouvelle date souhaitée'),h=input(area,'Heure souhaitée');date.value='2027-01-21';h.value='14:30';await click(button(area,'Transmettre ma demande'));eq(requests.length,0);
 date.value='2027-01-24';await click(button(area,'Transmettre ma demande'));eq(requests.length,1);eq(calls.find(x=>x.name.endsWith('_demander_v2')).args.p_date,'2027-01-24');eq(Object.hasOwn(calls.find(x=>x.name.endsWith('_demander_v2')).args,'p_montant_centimes'),false);eq(!!button(area,'Transmettre ma demande'),false);eq(area.textContent.includes('en attente de HelixCar'),true);
 role='admin';await api.adminInbox();let inbox=documentMock('hc-stockage-prolongation-inbox');eq(inbox.textContent.includes('1 demande de prolongation'),true);await click(button(inbox,'Examiner la demande'));let adminArea=fiche.querySelector('[data-hc-stockage-prolongation]');eq(!!adminArea,true);eq(!!button(adminArea,'Envoyer la proposition'),true);eq(!!button(adminArea,'Refuser la demande'),true);eq(!!button(adminArea,'Préparer la proposition'),false);
 await click(button(adminArea,'Refuser la demande'));eq(requests[0].etat,'en_attente');input(adminArea,'Motif du refus').value='Planning indisponible';await click(button(adminArea,'Refuser la demande'));eq(requests[0].etat,'refusee_admin');eq(documentMock('hc-stockage-prolongation-inbox'),null);
 // New request after refusal, then alternate proposal chosen by admin.
 role='client';card.replaceChildren();await api.client([{id:'c',type_service:'stockage'}],zone);area=card.querySelector('[data-hc-stockage-prolongation]');eq(area.textContent.includes('Planning indisponible'),true);input(area,'Nouvelle date souhaitée').value='2027-01-25';await click(button(area,'Transmettre ma demande'));eq(requests.length,2);
 role='admin';fiche.replaceChildren();await api.adminInbox();inbox=documentMock('hc-stockage-prolongation-inbox');await click(button(inbox,'Examiner la demande'));adminArea=fiche.querySelector('[data-hc-stockage-prolongation]');input(adminArea,'Date proposée').value='2027-01-23';input(adminArea,'Heure proposée').value='15:00';input(adminArea,'Supplément total').value='36,50';await click(button(adminArea,'Envoyer la proposition'));eq(requests[1].etat,'proposee');eq(offers[0].date_apres,'2027-01-23');eq(offers[0].montant_centimes,3650);
 role='convoyeur';const before=calls.length;await api.client([{id:'c',type_service:'stockage'}],zone);await api.adminInbox();eq(calls.length,before);
 console.log(`${n} UI assertions passed (DOM fixture, request, rejection, alternative, role isolation)`);
}
function documentMock(id){return root.all().find(x=>x.id===id)||null;}
main().catch(e=>{console.error(e);process.exit(1)});
