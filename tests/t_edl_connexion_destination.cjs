const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const html=fs.readFileSync('index.html','utf8'),start=html.indexOf('function _hcDestinationApresConnexion()'),end=html.indexOf("window.addEventListener('DOMContentLoaded'",start);assert.ok(start>=0&&end>start);
const ctx=vm.createContext({URLSearchParams,window:{location:{search:'',hash:''}}});vm.runInContext(html.slice(start,end),ctx);
for(const suffix of ['DEP','ARR','RDEP','RARR']){const code='HC-2026-0039/'+suffix;ctx.window.location.search='?connexion=1&edl='+encodeURIComponent(code);assert.equal(ctx._hcDestinationApresConnexion(),'edl.html?code='+encodeURIComponent(code));}
for(const bad of ['https://example.invalid','//example.invalid/ARR','../dashboard.html/ARR','HC-2026-0039/ARR?evil=1','HC-2026-0039/XXX']){ctx.window.location.search='?connexion=1&edl='+encodeURIComponent(bad);assert.equal(ctx._hcDestinationApresConnexion(),'dashboard.html');}
ctx.window.location.search='?connexion=1&mes_missions=1';assert.equal(ctx._hcDestinationApresConnexion(),'dashboard.html?mes_missions=1');
ctx.window.location.search='?connexion=1&devis_id=11111111-2222-4333-8444-555555555555';assert.equal(ctx._hcDestinationApresConnexion(),'devis.html?id=11111111-2222-4333-8444-555555555555');
console.log('PASS : retour connexion exact pour DEP/ARR/RDEP/RARR ; URL externe interdite ; mes missions et devis préservés.');
