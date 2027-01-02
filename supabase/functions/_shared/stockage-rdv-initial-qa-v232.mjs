/* Recette V232 : rendu pur du mail initial de rendez-vous stockage. Aucun transport, aucune modification de file ni activation. Les données doivent venir d'une projection serveur authentifiée, isolée et vérifiée avant tout raccordement. */
export function renderInitialStockageQa(input) {
  "use strict";
  const {reference,prenom='',vehicleCount,depotClient,recuperationClient,dateDepot,heureDepot,dateRecuperation,heureRecuperation,recette, email}=input ?? {};
  const HOST='helixcar-i89b-git-codex-helix-b25bf8-kibaly500-commits-projects.vercel.app';
  if(recette!==true||!/^helixcarpro\+qa-[a-z0-9._-]+@gmail\.com$/i.test(email??'')||!/^DEV-\d{4}-\d{4,8}$/.test(reference??'')||!Number.isInteger(vehicleCount)||vehicleCount<1||vehicleCount>100||typeof depotClient!=='boolean'||typeof recuperationClient!=='boolean'||(!depotClient&&!recuperationClient))throw Error('UNSAFE_CONTEXT');
  const validDate=(d)=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(d??''))return false;const dt=new Date(d+'T00:00:00Z');return !Number.isNaN(dt.valueOf())&&dt.toISOString().slice(0,10)===d};
  const dateFr=d=>d.split('-').reverse().join('/');
  const format=(d,h)=>{if(!validDate(d)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(h??''))throw Error('UNSAFE_APPOINTMENT');return 'le '+dateFr(d)+' à '+h;};
  if(depotClient&&recuperationClient&&dateDepot+'T'+heureDepot>=dateRecuperation+'T'+heureRecuperation)throw Error('UNSAFE_ORDER');
  const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const firstName=String(prenom).trim().split(/\s+/)[0].slice(0,40);
  const number=vehicleCount===1?'1 véhicule':vehicleCount+' véhicules';
  const label=vehicleCount===1?'de votre véhicule':'de vos '+vehicleCount+' véhicules';
  const url='https://'+HOST+'/index.html?connexion=1&stockage_devis='+encodeURIComponent(reference);
  const title='Vos rendez-vous de stockage prévus';
  const rows=[];
  if(depotClient)rows.push(['Dépôt '+label,format(dateDepot,heureDepot)]);
  if(recuperationClient)rows.push(['Récupération '+label,format(dateRecuperation,heureRecuperation)]);
  const opening=[firstName?'Bonjour '+firstName+',':'Bonjour,','Le paiement du devis '+reference+' a bien été enregistré. Il concerne '+number+'.','Voici les créneaux prévus pour les déplacements que vous effectuez vous-même.'];
  const closing=['Point de remise HelixCar : 12 rue de l’Université, 93160 Noisy-le-Grand.','Le lieu de stockage est distinct du point de remise.','Ces rendez-vous ne constituent pas une autorisation de prise en charge : le justificatif d’assurance et les informations du dossier doivent être vérifiés par HelixCar. Ne vous déplacez pas avant validation de votre dossier.','Dans votre espace client, vous retrouverez les créneaux actualisés pour chaque véhicule et les informations à compléter.'];
  const text=[...opening,...rows.map(([k,v])=>k+' : '+v+'.'),...closing,'Voir mon dossier de stockage : '+url,'À bientôt, L’équipe HelixCar','Scénario de recette : aucun déplacement ni paiement à effectuer.'].join('\n\n');
  const html='<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#14243b;line-height:1.55"><table role="presentation" width="100%" cellspacing="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="100%" cellspacing="0" style="max-width:560px;background:#fff;border:1px solid #dce4ee;border-radius:12px"><tr><td style="height:5px;background:#234b85">&nbsp;</td></tr><tr><td style="padding:24px"><strong style="font-size:23px">HELIXCAR</strong><h1 style="font-size:22px">'+esc(title)+'</h1>'+opening.map(x=>'<p>'+esc(x)+'</p>').join('')+'<table role="presentation" width="100%" cellspacing="0" style="background:#f5f8fc;border-radius:8px">'+rows.map(([k,v])=>'<tr><td style="padding:12px"><strong>'+esc(k)+'</strong><br>'+esc(v)+'</td></tr>').join('')+'</table>'+closing.map(x=>'<p>'+esc(x)+'</p>').join('')+'<p style="text-align:center;margin:24px 0"><a style="display:inline-block;background:#234b85;color:white;padding:13px 20px;border-radius:7px;text-decoration:none" href="'+esc(url)+'">Voir mon dossier de stockage</a></p><p>À bientôt,<br>L’équipe HelixCar</p><p style="color:#526174;font-size:12px">Scénario de recette : aucun déplacement ni paiement à effectuer.</p></td></tr></table></td></tr></table></body></html>';
  return {subject:'[TEST HELIXCAR] '+title+' — '+reference,text,html,url};
}
