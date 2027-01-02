/* Couleurs des deux formulaires intégrés client. Ni structure ni données modifiées. */
(function(){
 'use strict';
 const id='hc-dashboard-request-color-v24';
 function valid(url,mode){
  if(url.origin!==location.origin||url.pathname!=='/index.html'||url.hash||url.username||url.password)return false;
  const p=url.searchParams;if(p.getAll('integre').length!==1||p.get('integre')!=='1'||[...p.entries()].length!==2)return false;
  if(mode==='demande')return p.getAll('nouvelle-demande').length===1&&p.get('nouvelle-demande')==='1';
  return mode==='completion'&&p.getAll('completer').length===1&&!!p.get('completer');
 }
 function css(mode,dark){
  const scope='body.hc-integre.hc-mode-'+mode+':not(.hc-mode-'+(mode==='demande'?'completion':'demande')+')';
  const modal=scope+' '+(mode==='demande'?'#modal-client':'#modal-completer');
  const bg=dark?'#111b29':'#f5f8fc',surface=dark?'#1b2839':'#fff',ink=dark?'#e3edf8':'#17283d',muted=dark?'#c4d2e6':'#53657d',line=dark?'#485b72':'#8c9db1',tint=dark?'#25364a':'#edf5ff',blue=dark?'#a7d1ff':'#18549a',focus=dark?'#79b9ff':'#2664b4';
  const gradient='linear-gradient(180deg,rgba(255,255,255,.07),transparent 52%),linear-gradient(105deg,#18549a 0%,#28416f 45%,#a43b48 100%)';
  const s=[];const rule=(sel,props)=>s.push(sel+'{'+props+'}');
  const q=sel=>modal+' :is('+sel+')';
  rule(scope,`background-color:${bg}!important;color:${ink}!important;`);
  rule(modal,`color-scheme:${dark?'dark':'light'};--ink:${ink};--paper:${surface};--accent:${blue};--accent-hover:#18549a;--hc-field-bg:none;--hc-field-border:${line};color:${ink}!important;background-color:${bg}!important;`);
  rule(q('.modal,.form-step,.hc-step2-acc,.hc-step2-acc-body,.veh-sous-accordeon,.veh-sous-barre,.veh-sous-contenu,.veh-contenu,.veh-message,.hc-intro-card,#completer-progression'),`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
  rule(q('#completer-progression span'),`color:${muted}!important`);
  rule(modal+' #completer-progression progress::-webkit-progress-bar',`background:${tint}!important`);
  rule(modal+' #completer-progression progress::-webkit-progress-value',`background:#18549a!important`);
  rule(modal+' #completer-progression progress::-moz-progress-bar',`background:#18549a!important`);
  if(dark)rule(q('.completion-brand img'),`background-color:#edf5ff!important;mix-blend-mode:normal!important;`);
  rule(q('h1,h2,h3,h4,label,strong,.modal-section-title,.chrono-section,.chrono-flotte-titre,.veh-entete,.veh-sous-barre,.completion-received dd'),`color:${ink}!important;`);
  rule(q('.modal>p,.modal-form-group>p,small,.chrono-flotte-txt,.hc-opt-desc,.brouillon-carte-sous,.completion-known,.completion-brand span,.completion-help,.completion-section,.completion-received dt,.completion-eyebrow,#completer-guide,#completer-progression,#completer-sous-titre'),`color:${muted}!important;`);
  rule(q('input:not([type=radio],[type=checkbox],[type=button],[type=submit]),select,textarea,.hc-select-btn'),`background:${surface}!important;background-image:none!important;color:${ink}!important;-webkit-text-fill-color:${ink}!important;caret-color:${blue}!important;border-color:${line}!important;`);
  rule(q('input:not([type=radio],[type=checkbox]):focus,select:focus,textarea:focus,.hc-select-wrap.open .hc-select-btn'),`background:${surface}!important;color:${ink}!important;-webkit-text-fill-color:${ink}!important;border-color:${focus}!important;outline-color:${focus}!important;`);
  rule(q('input,textarea')+'::placeholder',`color:${muted}!important;-webkit-text-fill-color:${muted}!important;`);
  rule(q('input[type=radio],input[type=checkbox]'),`accent-color:#18549a!important;`);
  rule(q('.radio-opt,.hc-select-menu,.hc-select-option,.brouillon-carte,.completion-card,.completion-edit-actions button,.completion-choice,.completion-edit,.btn-compteur,.btn-step-prev,.btn-step-back'),`color:${ink}!important;background:${surface}!important;border-color:${line}!important;`);
  rule(q('.radio-opt:has(input:checked),.radio-opt.selected,.hc-select-option.selected,.step-indicator-item:not(.active):not(.done) .step-indicator-num'),`background:${tint}!important;color:${blue}!important;border-color:${focus}!important;`);
  rule(q('.radio-opt span,.hc-select-btn span'),`color:inherit!important;`);
  rule(q('.step-indicator-line'),`background-color:${line}!important;`);
  rule(q('.step-indicator-item.active .step-indicator-num,.step-indicator-item.active+.step-indicator-line'),`background:#18549a!important;color:#fff!important;-webkit-text-fill-color:#fff!important;border-color:#18549a!important;`);
  rule(q('.step-indicator-item.done .step-indicator-num'),`background:${dark?'#244439':'#eaf5ee'}!important;color:${dark?'#adf0c2':'#276640'}!important;border-color:${dark?'#416852':'#276640'}!important;`);
  // CTA opérationnels, sauf désactivés et annulation. Aucun changement de taille ou de rôle.
  const cta=mode==='demande'?'button.btn-primary:not(:disabled,[aria-disabled=true],.btn-danger,.btn-red),.form-step-nav .btn-step-next:not(:disabled,[aria-disabled=true]),.brouillon-btn-principal:not(:disabled),.veh-sous-valider:not(:disabled,[aria-disabled=true]),.veh-btn-valider:not(:disabled,[aria-disabled=true])': '#completer-envoyer:not(:disabled),[data-enregistrer-groupe]:not(:disabled),.completion-edit-save:not(:disabled),.completion-choice[aria-pressed=true]:not(:disabled)';
  rule(q(cta),`background:${gradient}!important;color:#fff!important;-webkit-text-fill-color:#fff!important;border-color:#18549a!important;`);
  rule(q(cta)+':hover',`background:${gradient}!important;color:#fff!important;-webkit-text-fill-color:#fff!important;border-color:#123d70!important;`);
  rule(q('button:disabled'),`color:${muted}!important;background:${tint}!important;border-color:${line}!important;`);
  rule(q('.field-required'),`color:${dark?'#ffb6bc':'#b42336'}!important;`);
  rule(q('input[aria-invalid=true],select[aria-invalid=true],textarea[aria-invalid=true]'),`border-color:${dark?'#edb75d':'#97551f'}!important;`);
  rule(q('.hc-note--succes,.completer-etat--complet'),`color:${dark?'#adf0c2':'#276640'}!important;background:${dark?'#244439':'#eaf5ee'}!important;`);
  rule(q('.completion-pending,.completion-correction,.completer-etat:not(.completer-etat--complet,.completer-etat--attente)'),`color:${dark?'#f6d69d':'#87511e'}!important;background:${dark?'#493c2a':'#fff1e3'}!important;`);
  rule(q('.completer-etat--attente,.completion-edit,.completion-edit-cancel,#completer-retour,.brouillon-btn-secondaire,.hc-help-btn'),`color:${blue}!important;border-color:${line}!important;`);
  rule(modal+' .completer-groupe::after',`color:${muted}!important;`);
  if(mode==='demande'){
   // Les blocs créés APRÈS le clic sur un service ont leurs propres styles.
   rule(q('#bloc-stockage,#bloc-nb-vehicules,#bloc-flotte,#bloc-socle-nettoyage,#bloc-socle-professionnel,#bloc-nettoyage-orga,#bloc-convoyage-dispo,.hc-step2-acc-head,.hc-step2-acc-body,.veh-sous-barre,.veh-sous-contenu,.veh-contenu,.veh-fiche,.veh-entete,.veh-message,.hc-intro-card'),`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
   rule(q('#bloc-stockage-resume,#info-lieu-stockage'),`background:${tint}!important;background-image:none!important;color:${ink}!important;border-color:${line}!important;border-left-color:${focus}!important;`);
   rule(q('.hc-step2-acc-index,.veh-sous-num,.veh-num'),`background:${tint}!important;color:${blue}!important;border-color:${line}!important;`);
   rule(q('.hc-step2-acc-title,.veh-sous-titre,.veh-titre,#stock-duree,.veh-message,.veh-sous-resume'),`color:${ink}!important;`);
   rule(q('.hc-step2-acc-chevron,.veh-sous-chevron,.field-optional-hint,.hc-select-option,.veh-sous-effacer,.veh-btn-effacer'),`color:${muted}!important;`);
   rule(q('#nb-vehicules,#stock-debut,#stock-fin,#stock-notes,#stock-heure-entree,#stock-heure-sortie,.modal-form-group input:not([type=checkbox],[type=radio],[type=button],[type=submit]),.modal-form-group select,.modal-form-group textarea'),`background:${surface}!important;background-image:none!important;color:${ink}!important;-webkit-text-fill-color:${ink}!important;border-color:${line}!important;`);
   rule(modal+' :is(#stock-notes,.modal-form-group textarea,.modal-form-group input)::placeholder',`color:${muted}!important;-webkit-text-fill-color:${muted}!important;opacity:1!important;`);
   rule(q('.veh-sous-accordeon.termine,.veh-sous-accordeon.termine>.veh-sous-barre,.veh-sous-accordeon.termine>.veh-sous-contenu'),`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
   rule(q('.veh-sous-accordeon.termine .veh-sous-num'),`background:${dark?'#244439':'#eaf5ee'}!important;color:${dark?'#adf0c2':'#276640'}!important;`);
   rule(q('#bloc-nb-vehicules.hc-stock-inline,#bloc-nb-vehicules.hc-stock-inline>.hc-step2-acc-body'),`background:transparent!important;`);
   rule(q('.veh-sous-effacer,.veh-btn-effacer'),`background:${surface}!important;color:${dark?'#ffb6bc':'#b42336'}!important;border-color:${line}!important;`);
   rule(q('button[aria-disabled=true],button:disabled'),`background:${tint}!important;color:${muted}!important;-webkit-text-fill-color:${muted}!important;border-color:${line}!important;`);
   const cal=scope+' .hc-cal';
   rule(cal+', '+cal+' :is(.hc-cal-entete,.hc-cal-joursemaine,.hc-cal-grille,.hc-cal-legende,.hc-cal-actions)',`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
   rule(cal+' :is(.hc-cal-titre,.hc-cal-nav,.hc-cal-joursemaine span,.hc-cal-jour:not(:disabled),.hc-cal-action-effacer,.hc-cal-legende)',`color:${ink}!important;`);
   rule(cal+' .hc-cal-jour:disabled:not([data-hc-repere])',`color:${muted}!important;`);
   rule(cal+' :is(.hc-cal-jour--p1-borne,.hc-cal-action-ok:not(:disabled))',`background:${gradient}!important;color:#fff!important;border-color:#18549a!important;`);
   rule(cal+' .hc-cal-jour--p1-inter',`background:${tint}!important;color:${ink}!important;`);
   rule(cal+' :is(.hc-cal-jour--p2-borne,.hc-cal-jour--transition,.hc-cal-jour--double,.hc-cal-jour--triple)',`color:#fff!important;`);
   rule(cal+' .hc-cal-jour--p2-inter',`background:${dark?'#443650':'#f0eafa'}!important;color:${ink}!important;`);
   rule(scope+' :is(.hc-help-popover,.hp-overlay .hp-panel,.hp-overlay .hp-box)',`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
  }
  if(dark){
   // Zones de la vraie demande dont les fonds clairs sont écrits en ligne.
   rule(q('[style*="background:#fff"],[style*="background:#FCFBFA"],[style*="background:#FAF8F6"],[style*="background:#f8f8f8"],[style*="background:#f5f5f5"],.veh-fiche,.veh-sous-accordeon,.hc-step2-acc'),`background-color:${surface}!important;border-color:${line}!important;`);
   rule(q('[style*="color:#666"],[style*="color:#555"],[style*="color:#444"],[style*="color:#4B5563"],[style*="color:#6B7280"]'),`color:${muted}!important;`);
   rule(q('input:-webkit-autofill'),`-webkit-text-fill-color:${ink}!important;-webkit-box-shadow:0 0 0 1000px ${surface} inset!important;box-shadow:0 0 0 1000px ${surface} inset!important;`);
  }
  if(mode==='completion'){
   const confirm=scope+' .hc-completion-confirm';
   rule(confirm,`background:${surface}!important;color:${ink}!important;border-color:${focus}!important;`);
   rule(confirm+' :is(h2,p)',`color:${ink}!important;`);
   rule(confirm+' button',`background:${surface}!important;color:${ink}!important;border-color:${line}!important;`);
   rule(confirm+' [data-confirm]:not(:disabled)',`background:${gradient}!important;color:#fff!important;-webkit-text-fill-color:#fff!important;border-color:#18549a!important;`);
  }
  return s.join('\n');
 }
 function theme(){
  const frame=document.getElementById('client-demande-cadre');if(!frame)return;
  try{
   const doc=frame.contentDocument;if(!doc||!doc.head)return;
   const existing=doc.getElementById(id),mode=window._hcCadreMode,src=frame.getAttribute('src');
   if(typeof currentRole==='undefined'||currentRole!=='client'||!src||!['demande','completion'].includes(mode)) {existing?.remove();return;}
   const declared=new URL(src,location.href),actual=new URL(doc.URL);
   if(!valid(declared,mode)||!valid(actual,mode)||declared.href!==actual.href){existing?.remove();return;}
   const dark=document.documentElement.classList.contains('hc-mode-sombre'),key=mode+':'+dark;
   if(existing?.dataset.theme===key)return;
   const sheet=existing||doc.createElement('style');sheet.id=id;sheet.media='screen';sheet.dataset.theme=key;sheet.textContent=css(mode,dark);if(!existing)doc.head.append(sheet);
  }catch(_){/* navigation hors origine, aucune injection */}
 }
 function init(){const f=document.getElementById('client-demande-cadre');if(!f)return;f.addEventListener('load',theme);window.addEventListener('hc:page',theme);new MutationObserver(theme).observe(document.documentElement,{attributes:true,attributeFilter:['class']});theme();}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
