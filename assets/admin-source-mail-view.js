/* Fiche de recontact ciblée. Données textuelles rendues sans HTML injecté. */
(function(root){'use strict';if(root.HCAdminContactMail)return;
let current=null;function node(tag,text){const e=document.createElement(tag);if(text!=null)e.textContent=String(text);return e;}
function show({row,guard,retour}){
 if(!row||typeof guard!=='function'||!guard())return false;
 current?.dispose();const dialog=node('dialog'),head=node('header'),h=node('h2','Demande de recontact'),close=node('button','Fermer');close.type='button';close.className='btn btn-outline';head.append(h,close);dialog.className='hc-suivi hc-suivi-client';dialog.setAttribute('aria-label','Demande de recontact');const body=node('div');body.className='hc-suivi-content';const card=node('article');card.className='card';const titre=node('h3',[row.prenom,row.nom].filter(Boolean).join(' ')||'Demande reçue');card.append(titre);
 function field(label,value,href){const d=node('div'),lab=node('strong',label),v=node(href?'a':'p',value||'—');d.className='hc-doc-context-recap';if(href)v.href=href;v.style.whiteSpace='pre-wrap';v.style.overflowWrap='anywhere';d.append(lab,v);card.append(d);}
 const t=String(row.telephone||'').trim(),mail=String(row.email||'').trim(),plainTel=t.replace(/[\s()-]/g,'');const date=new Date(row.created_at||'');field('Date',Number.isFinite(date.getTime())?date.toLocaleString('fr-FR',{timeZone:'Europe/Paris'}):null);field('Téléphone',t,/^\+?[0-9]{7,16}$/.test(plainTel)?'tel:'+plainTel:null);field('E-mail',mail,/^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(mail)?'mailto:'+mail:null);field('Profil',row.profil);field('Motif',row.motif);field('Message',row.message);body.append(card);dialog.append(head,body);document.body.append(dialog);
 const self={dispose(){self.returning=false;if(dialog.open)dialog.close();else dialog.remove();},returning:true};current=self;const stale=()=>{if(!guard())self.dispose();};const finish=()=>{root.removeEventListener('hc:role-ready',stale);root.removeEventListener('hc-session-fermee',stale);dialog.remove();if(current===self)current=null;if(self.returning&&guard())retour?.();};root.addEventListener('hc:role-ready',stale);root.addEventListener('hc-session-fermee',stale);dialog.addEventListener('close',finish,{once:true});close.onclick=()=>dialog.close();dialog.showModal();return true;
}
root.HCAdminContactMail=Object.freeze({show});
})(window);
