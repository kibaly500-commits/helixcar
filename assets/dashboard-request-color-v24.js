/* Couleur des actions de la demande client intégrée uniquement. La vitrine, le devis et le PDF restent intacts. */
(function(){
 'use strict';
 const id='hc-dashboard-request-color-v24';
 function isDemand(url){return url.origin===location.origin&&url.pathname==='/index.html'&&url.searchParams.get('integre')==='1'&&url.searchParams.get('nouvelle-demande')==='1'&&!url.searchParams.has('completer')&&!url.searchParams.has('devis');}
 function theme(){
  const frame=document.getElementById('client-demande-cadre');if(!frame)return;
  try {
   if(typeof currentRole==='undefined'||currentRole!=='client'||window._hcCadreMode!=='demande')return;
   const src=frame.getAttribute('src');if(!src||!isDemand(new URL(src,location.href)))return;
   const doc=frame.contentDocument;if(!doc||!doc.head||!isDemand(new URL(doc.URL))||doc.getElementById(id))return;
   const sheet=doc.createElement('style');sheet.id=id;sheet.media='screen';sheet.textContent=`body.hc-integre.hc-mode-demande #modal-client button.btn-primary,body.hc-integre.hc-mode-demande #modal-client .form-step-nav .btn-step-next,body.hc-integre.hc-mode-demande #modal-client .brouillon-btn-principal{background:#18549a!important;border-color:#18549a!important;color:#fff!important;box-shadow:0 9px 24px rgba(24,84,154,.16)!important}body.hc-integre.hc-mode-demande #modal-client button.btn-primary:not(:disabled):hover,body.hc-integre.hc-mode-demande #modal-client .form-step-nav .btn-step-next:not(:disabled):hover,body.hc-integre.hc-mode-demande #modal-client .brouillon-btn-principal:not(:disabled):hover{background:#123d70!important;border-color:#123d70!important;box-shadow:0 12px 28px rgba(24,84,154,.20)!important}`;doc.head.append(sheet);
  }catch(_){/* navigation ailleurs : aucune injection */}
 }
 function init(){const f=document.getElementById('client-demande-cadre');if(!f)return;f.addEventListener('load',theme);window.addEventListener('hc:page',theme);theme();}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
