/* V32.1 : cette ancienne synchronisation ne pilote plus que la fidélité.
   La mission type utilise son unique horloge CSS, sans deux animations concurrentes. */
(function () {
  'use strict';
  var style = document.createElement('style');
  style.textContent = `
    .loyalty-track .track-line::before,.loyalty-track .track-line::after{display:none!important}
    .loyalty-track .node-circle{animation:none!important;transition:none!important}
    .hc-sync-line{position:absolute;height:2px;background:rgba(245,242,234,.16);pointer-events:none}
    .hc-sync-fill{display:block;height:100%;background:linear-gradient(90deg,var(--accent) 0%,var(--accent) 90%,#fff 100%);
      box-shadow:0 0 7px rgba(229,72,77,.55)}
    .loyalty-track .track-line{overflow:visible;display:block}
    .loyalty-track .node-circle{border-color:rgba(255,255,255,.15);color:inherit;box-shadow:none;transform:none}
    .loyalty-track .node-circle.hc-reached{border-color:var(--accent);color:var(--accent);
      box-shadow:0 0 15px rgba(229,72,77,.3)}
  `;
  document.head.appendChild(style);
  var groups = [];
  document.querySelectorAll('.loyalty-track').forEach(function (root) {
    var nodes = Array.from(root.querySelectorAll('.node-circle'));
    var line = root.querySelector('.track-line');
    if (!line || nodes.length < 2) return;
    line.classList.add('hc-sync-line');
    var fill = document.createElement('span'); fill.className = 'hc-sync-fill'; line.appendChild(fill);
    groups.push({root:root,nodes:nodes,line:line,fill:fill});
  });
  var reduced = matchMedia('(prefers-reduced-motion: reduce)');
  var origin = performance.now();
  // Exportée pour vérifier les seuils exacts à différentes largeurs.
  window._hcRendreProgressionVitrine = function (progress) {
    groups.forEach(function (g) {
      if (!g.root.getClientRects().length || !g.root.offsetWidth) return;
      var rect = g.root.getBoundingClientRect();
      var centers = g.nodes.map(function (n) { var r=n.getBoundingClientRect();return {x:r.left+r.width/2,y:r.top+r.height/2}; });
      var first=centers[0],last=centers[centers.length-1],vertical=Math.abs(last.y-first.y)>Math.abs(last.x-first.x);
      var width=vertical?last.y-first.y:last.x-first.x;
      g.line.style.left=(first.x-rect.left)+'px';g.line.style.right='auto';
      g.line.style.top=(first.y-rect.top-(vertical?0:1))+'px';
      g.line.style.width=(vertical?2:width)+'px';g.line.style.height=(vertical?width:2)+'px';
      g.fill.style.width=(vertical?100:progress*100)+'%';g.fill.style.height=(vertical?progress*100:100)+'%';
      g.line.dataset.direction=vertical?'vertical':'horizontal';
      centers.forEach(function(c,i){g.nodes[i].classList.toggle('hc-reached',(vertical?c.y-first.y:c.x-first.x) <= progress*width + 0.01);});
    });
  };
  function frame(now) {
    var phase=((now-origin)%12000)/12000;
    window._hcRendreProgressionVitrine(reduced.matches ? 1 : Math.min(1,phase/0.85));
    if (!reduced.matches) requestAnimationFrame(frame);
  }
  reduced.addEventListener('change',function(){origin=performance.now();frame(origin);});
  window.addEventListener('resize',function(){if(reduced.matches)window._hcRendreProgressionVitrine(1);});
  frame(origin);
})();
