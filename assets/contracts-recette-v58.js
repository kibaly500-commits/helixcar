/* Simulation only. Aucun appel réseau, stockage local, document réel ni signature.
 * Une fixture injectée hors dépôt + origine loopback sont toutes deux nécessaires.
 * Le module reste inerte sur les pages hébergées, y compris toutes les previews.
 */
(function(w,d){
 'use strict';
 var bridge=w.__HC_CONTRACTS_RECIPE__;
 if(!['127.0.0.1','localhost','[::1]'].includes(w.location.hostname)||!bridge||bridge.mode!=='simulation_only'||typeof bridge.request!=='function')return;
 var endpoint=bridge.request.bind(bridge);
 function node(tag,text){var n=d.createElement(tag);if(text)n.textContent=text;return n;}
 function btn(label,fn,cls){var b=node('button',label);b.type='button';b.className=cls||'btn btn-outline';b.addEventListener('click',fn);return b;}
 function status(parent,text){var p=node('p',text);p.setAttribute('role','status');parent.appendChild(p);return p;}
 function section(parent,id,title){var old=d.getElementById(id);if(old)old.remove();var s=node('section');s.id=id;s.className='hc-contract-recette card';s.setAttribute('aria-label',title);s.appendChild(node('h3',title));var notice=node('p','Simulation uniquement · aucun engagement, aucun e-mail et aucun paiement réel.');notice.className='hc-contract-banner';s.appendChild(notice);parent.prepend(s);return s;}
 function validHex(hex){return typeof hex==='string' && hex.length%2===0 && hex.length<=2000000 && /^255044462d[0-9a-f]+$/i.test(hex);}
 function downloadPdf(hex,name){
   if(!validHex(hex))throw Error('Document indisponible');
   var bytes=new Uint8Array(hex.length/2);for(var i=0;i<bytes.length;i++)bytes[i]=parseInt(hex.slice(i*2,i*2+2),16);
   var url=URL.createObjectURL(new Blob([bytes],{type:'application/pdf'}));var a=node('a');a.href=url;a.download=name;a.rel='noopener';d.body.appendChild(a);a.click();a.remove();setTimeout(function(){URL.revokeObjectURL(url);},30000);
 }
 function hashDetail(parent,hash){var details=node('details');details.appendChild(node('summary','Empreinte du document'));var code=node('code',hash);code.className='hc-contract-hash';details.appendChild(code);parent.appendChild(details);}
 function textProof(parent,c){
   var p=node('p','Version : '+c.version+' · preuve fictive enregistrée le '+new Date(c.accepted_at).toLocaleString('fr-FR'));parent.appendChild(p);
   hashDetail(parent,c.hash);
 }
 function addCopy(parent,id,admin){
  var line=status(parent,'');
  var b=btn('Télécharger ma copie de simulation',async function(){
    b.disabled=true;
    try{var c=await endpoint({action:admin?'admin_copy':'copy',acceptanceId:id});if(!c.ok||c.status!=='simulation_only')throw Error('copy');downloadPdf(c.pdf_hex,'HelixCar-contrat-SIMULATION.pdf');line.textContent='Copie fictive téléchargée. Aucun e-mail envoyé.';}catch(e){line.textContent='Copie indisponible. Réessayez.';}finally{b.disabled=false;}
  });if(admin)b.textContent='Télécharger la copie de simulation';parent.appendChild(b);
 }
 function renderOffer(parent,context,onAccepted){
   var p=node('div');parent.appendChild(p);var note=status(p,'Chargement de la version de simulation…');
   var generation=0;
   async function load(){
     var seq=++generation;p.replaceChildren();note=status(p,'Chargement de la version de simulation…');
     try{
       var data=await endpoint(Object.assign({action:'offer'},context));if(seq!==generation||!p.isConnected)return;
       if(!data.ok||data.simulation!==true||!validHex(data.pdf_hex)||!/^([a-f0-9]{64})$/.test(data.hash))throw Error('offer');
       p.replaceChildren();p.appendChild(node('p','Document applicable : '+data.version_code));hashDetail(p,data.hash);
       if(Array.isArray(data.annexes)&&data.annexes.length)p.appendChild(node('p','Annexes figées : '+data.annexes.map(x=>typeof x==='string'?x:(x.title||x.code||'Annexe')).join(', ')));
       p.appendChild(btn('Ouvrir le PDF de simulation',function(){downloadPdf(data.pdf_hex,'HelixCar-document-SIMULATION.pdf');}));
       var existing=await endpoint({action:'current_receipt',offerId:data.offer_id});if(seq!==generation||!p.isConnected)return;
       if(existing.ok&&existing.receipt){
         textProof(p,existing.receipt);addCopy(p,existing.receipt.acceptance_id,false);
         status(p,'Acceptation de simulation déjà enregistrée.');if(onAccepted)onAccepted();return;
       }
       var lab=node('label');lab.className='hc-contract-consent';var check=node('input');check.type='checkbox';lab.appendChild(check);lab.appendChild(node('span',' J’accepte explicitement ce document de simulation (sans valeur de signature).'));p.appendChild(lab);
       var message=status(p,'');var action=btn('Enregistrer mon acceptation de simulation',async function(){
         if(!check.checked)return;
         action.disabled=true;check.disabled=true;message.textContent='Vérification de la preuve fictive…';
         try{
           var proof=await endpoint({action:'prepare_simulated_proof',offerId:data.offer_id,hash:data.hash});
           if(!proof.ok||!proof.proof)throw Error('proof');
           var result=await endpoint({action:'accept',offerId:data.offer_id,hash:data.hash,explicit:true,proof:proof.proof});
           if(!result.ok||result.status!=='simulation_only'||!result.acceptanceId)throw Error('accept');
           await load();
         }catch(e){if(!p.isConnected)return;message.textContent='La preuve n’a pas été enregistrée. Réessayez ou actualisez si la version a changé.';check.disabled=false;action.disabled=!check.checked;}
       },'btn btn-primary');action.disabled=true;check.addEventListener('change',function(){action.disabled=!check.checked;});p.appendChild(action);
     }catch(e){if(seq!==generation||!p.isConnected)return;p.replaceChildren();status(p,'Document de simulation indisponible. Aucune acceptation possible.');p.appendChild(btn('Réessayer',load));}
   }
   load();
 }
 async function listCopies(parent,context,admin){
   var line=status(parent,'Chargement des copies de simulation…');
   try{
      var r=await endpoint(Object.assign({action:admin?'admin_history':'history'},context));if(!parent.isConnected)return;
      if(!r.ok||!Array.isArray(r.receipts))throw Error('history');
      line.textContent=r.receipts.length?'Copies de simulation archivées :':'Aucune copie de simulation enregistrée.';
      r.receipts.forEach(function(a){var div=node('article');div.className='hc-contract-copy';textProof(div,a);addCopy(div,a.acceptance_id,admin);parent.appendChild(div);});
   }catch(e){if(parent.isConnected)line.textContent='Historique indisponible.';}
 }
 function quote(parent,q,onAccepted){
   if(!q||!q.id)return;var decision=parent.querySelector('.question-actions')||parent.querySelector('.statut-final');var s=section(parent,'hc-contract-quote','Conditions applicables au devis');
   if(decision)decision.before(s);
   if(q.statut==='refuse'||q.version_obsolete||q.lecture_seule||q.prestation_depassee){listCopies(s,{quoteId:q.id},false);return;}
   if(q.statut==='accepte'){listCopies(s,{quoteId:q.id},false);return;}
   var accepter=parent.querySelector('#bouton-accepter-devis');
   if(accepter)accepter.disabled=true;
   status(s,'Consultez et acceptez le document de simulation avant d’accepter le devis. Le refus reste possible.');
   renderOffer(s,{quoteId:q.id},function(){if(accepter&&accepter.isConnected)accepter.disabled=false;if(onAccepted)onAccepted();});
 }
 async function page(id,role){
   var el=d.getElementById('page-'+id);
   if(!el)return;
   if(role==='client'&&id==='client-profil'){
     var c=section(el,'hc-contract-client-history','Mes contrats et CGV');listCopies(c,{},false);
   } else if(role==='convoyeur'&&(id==='convoyeur-profil'||id==='convoyeur-opportunites')){
     var p=section(el,'hc-contract-partner-'+id,'Mes contrats professionnels');
     try{
       var r=await endpoint({action:'scopes'});if(!p.isConnected)return;if(!r.ok||!Array.isArray(r.scopes))throw Error('scope');
       if(!r.scopes.length)status(p,'Aucun métier qualifié pour la simulation.');
       r.scopes.forEach(function(scope){var h=node('h4',scope.label);p.appendChild(h);renderOffer(p,{scope:scope.code});});
       if(id==='convoyeur-profil')listCopies(p,{},false);
     }catch(e){if(p.isConnected)status(p,'Métiers indisponibles.');}
   }
 }
 function adminPartner(id){var p=d.getElementById('dossier-content');if(!p||!id)return;var s=section(p,'hc-contract-admin-partner','Contrats du partenaire');var anchor=p.querySelector('#hc-dossier-etat-admin');if(anchor&&anchor.closest('section'))anchor.closest('section').after(s);listCopies(s,{subjectId:id},true);}
 function adminQuote(zone,id){if(!zone||!id)return;var s=section(zone.parentElement,'hc-contract-admin-quote','Preuve et copie du contrat client');zone.before(s);listCopies(s,{quoteId:id},true);}
 async function activation(zone){
    var s=section(zone,'hc-contract-activation','Validation de simulation avant activation');
    if(zone.id==='form-zone'){Array.from(zone.children).filter(x=>x!==s).forEach(function(n){n.hidden=true;n.style.display='none';});}
    try{var r=await endpoint({action:'scopes'});if(!s.isConnected)return;if(!r.ok||!Array.isArray(r.scopes)||!r.scopes.length)throw Error('scope');
      var activationMessage=node('p');activationMessage.setAttribute('role','status');var b=btn('Vérifier mon activation de simulation',async function(){b.disabled=true;activationMessage.textContent='Vérification…';try{var v=await endpoint({action:'simulate_activation'});activationMessage.textContent=v.ok?'Activation fictive admise · aucune création de compte réelle.':'Acceptation applicable manquante.';}catch(e){activationMessage.textContent='Vérification indisponible.';}finally{b.disabled=false;}},'btn btn-primary');
      r.scopes.forEach(function(scope){s.appendChild(node('h4',scope.label));renderOffer(s,{scope:scope.code});});s.appendChild(b);s.appendChild(activationMessage);
    }catch(e){status(s,'Identité de simulation non vérifiée. Aucune activation.');}
 }
 var css=node('style');css.textContent='.hc-contract-recette{box-sizing:border-box;padding:16px;margin:12px 0;border:1px solid #e6e2d9;border-radius:12px;background:#fff;color:#252525;overflow-wrap:anywhere;line-height:1.55}.hc-contract-recette h3,.hc-contract-recette h4{margin:0 0 8px;font-size:1rem}.hc-contract-banner{padding:9px 12px;background:#fff4db;color:#77500d;border-radius:6px;font-size:.84rem}.hc-contract-recette button{margin:8px 8px 8px 0;padding:10px 12px;min-height:44px;border:1px solid #ddd;border-radius:8px;background:#fff;color:#222;cursor:pointer;white-space:normal}.hc-contract-recette button.btn-primary{background:#a6343a;color:#fff;border-color:#a6343a}.hc-contract-recette button:disabled{opacity:.5;cursor:default}.hc-contract-hash{display:block;font-size:.7rem;word-break:break-all;margin:6px 0 10px}.hc-contract-consent{display:flex;align-items:flex-start;gap:6px;margin:12px 0;font-size:.9rem}.hc-contract-consent input{margin-top:5px;width:20px;height:20px;flex-shrink:0}.hc-contract-copy{border-top:1px solid #eee;padding:10px 0}@media(max-width:600px){.hc-contract-recette button{width:100%;margin-right:0}}';d.head.appendChild(css);
 w.HCContractsRecipe=Object.freeze({
  quote:quote,page:page,adminPartner:adminPartner,adminQuote:adminQuote,activation:activation,
  request:endpoint
 });
})(window,document);
