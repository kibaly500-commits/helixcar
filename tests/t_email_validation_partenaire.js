// Non-régression : l'e-mail de validation reste générique et les règles
// opérationnelles ne sont envoyées qu'avec une mission attribuée.
const L = require('./lib.js');
const fs = require('fs');

(async () => {
  const dashboard = fs.readFileSync(L.fichier('dashboard.html'), 'utf8');
  const serveur = fs.readFileSync(L.fichier('supabase/functions/partenaire-validation/index.ts'), 'utf8');
  const debutEnvoi = dashboard.indexOf('async function _appelerValidationPartenaire(');
  const debutValidation = dashboard.indexOf('function validerConvoyeur(');
  const finValidation = dashboard.indexOf('function refuserConvoyeur(', debutValidation);
  const envoi = dashboard.slice(debutEnvoi, debutValidation);
  const validation = dashboard.slice(debutValidation, finValidation);
  const debutMission = dashboard.indexOf('function envoyerEmailFicheMission(');
  const finMission = dashboard.indexOf('// ── HISTORIQUE / SUIVI DE MISSION', debutMission);
  const mission = dashboard.slice(debutMission, finMission);

  L.check('E1 : le changement de domaine du lien reste reporté au lot final',
    /HELIXCAR_URL_PUBLIQUE/.test(serveur)
      && /creer-compte-convoyeur\.html\?email=/.test(serveur));
  L.check('E2 : l’e-mail de validation ne contient plus les règles de mission',
    !/Quelques règles importantes|Tenue professionnelle|Annulation client|niveau de carburant/.test(serveur));
  L.check('E3 : l’e-mail de validation ne dit plus « À très vite sur la route »',
    !/À très vite sur la route/.test(serveur));
  L.check('E4 : l’e-mail de validation conserve une signature neutre',
    /Cordialement,\\nL'équipe HelixCar/.test(serveur));
  // Le mail navigateur ancien a été neutralisé. Les règles contractuelles
  // non validées restent hors des rappels neutres, et les consignes
  // opérationnelles restent accessibles uniquement depuis la mission attribuée.
  const {templates,renderMail}=await import('../supabase/functions/helixcar-mails-v56/catalogue.mjs');
  const vm=require('node:vm');
  const legacy=vm.runInNewContext(mission+';envoyerEmailFicheMission("TEST",{})',{});
  L.check('E5a : aucun envoi historique depuis le navigateur', legacy===false&&!/emailjs|fetch\(|Quelques règles importantes/.test(mission));
  const models=['mission_assigned_partner','mission_reminder_24_neutral','mission_reminder_3h','mission_reminder_30m','mission_reminder_immediate'];
  for(const id of models){
    const t=templates.find(x=>x.id===id);
    const r=renderMail(id,{prenom:'Camille',ref:'HC-2027-0001',moment:'demain à 9 h',details:{'Référence':'HC-2027-0001','Prestation':'Convoyage automobile','Date et heure':'03/01/2027 à 9 h'},actionUrl:'https://helixcar-qa.example.invalid/preview',allowedHosts:['helixcar-qa.example.invalid'],test:true,preview:true});
    const body=t.texte.join(' ');
    L.check('E5b : '+id+' reste destiné au partenaire affecté avec fiche et sans clause non validée',
      t.destinataire==='Partenaire affecté'&&!!t.action&&r.html.includes('helixcar-qa.example.invalid/preview')&&r.html.includes('Aperçu de recette')&&
      !/pénalité|Annulation client|48h avant|40 %|80 %|100 %/.test(body)&&
      /horaires|heure prévue|fiche mission|prise en charge/.test(body));
  }
  const assignment=templates.find(x=>x.id==='mission_assigned_partner').texte.join(' ');
  L.check('E5c : la confirmation renvoie aux consignes, horaires, documents et rémunération dans l’espace partenaire',
    /horaires/.test(assignment)&&/consignes/.test(assignment)&&/documents/.test(assignment)&&/rémunération/.test(assignment)&&/espace partenaire/.test(assignment));
  L.check('E6 : la validation attend réellement la réponse du service d’e-mail',
    /await _appelerValidationPartenaire\(id, 'valider'\)/.test(validation)
      && /resultat\.email_accepte/.test(validation));
  L.check('E7 : l’écran n’annonce plus un envoi lorsque le prestataire l’a refusé',
    /La validation est bien enregistrée, mais le lien de création de mot de passe n’a pas été envoyé/.test(validation));
  L.check('E8 : un partenaire actif sans compte peut recevoir un nouveau lien',
    /function renvoyerLienCreationPartenaire\(id\)/.test(dashboard)
      && /Renvoyer le lien/.test(dashboard)
      && /c\.auth_user_id/.test(dashboard)
      && /'renvoyerLienCreationPartenaire'/.test(dashboard));
  L.check('E9 : l’envoi automatique ne dépend plus d’EmailJS dans le navigateur',
    !/emailjs\.(send|sendForm)/.test(envoi + validation)
      && /functions\/v1\/partenaire-validation/.test(dashboard)
      && /fetch\(URL_FONCTION_VALIDATION_PARTENAIRE/.test(envoi));
  L.check('E10 : le serveur relit le destinataire et exige un administrateur actif',
    /from\("admins"\)/.test(serveur)
      && /from\("convoyeurs"\)/.test(serveur)
      && /to: \[destinataire\]/.test(serveur)
      && /destinataire = String\(partenaire\.email/.test(serveur));

  process.exit(L.results() ? 1 : 0);
})().catch(err=>{console.error(err);process.exit(1);});
