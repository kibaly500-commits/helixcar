// Pure presentation for the optional dossier history panel, no network,
 // no click-to-send. Text only; render in UI using textContent.
const statuses={
 REMIS_MESSAGERIE:'Remis à la messagerie',
 RECEPTION_VERIFIEE:'Réception vérifiée',
 RESULTAT_INCERTAIN:'Résultat à vérifier',
 TRANSMISSION_EN_COURS:'Transmission en cours',
 EN_COURS:'En cours',EN_FILE:'En attente d’envoi',
 ANOMALIE_TRANSPORT:'Anomalie de transmission',NON_ENVOYE:'Pas d’envoi enregistré'
};
const actions={
 DIAGNOSTIC_DEVIS:['Le serveur de messagerie a accepté ce mail. Vérifier les indésirables et la quarantaine.','Ouvrir le devis : vérifier la version et la validité, puis préparer un renvoi du même PDF si nécessaire.'],
 DIAGNOSTIC_AUTH:['Le serveur de messagerie a accepté ce mail. Vérifier les indésirables et la quarantaine.','Ouvrir le circuit sécurisé du compte pour vérifier si un nouveau lien est nécessaire. Ne jamais réutiliser un ancien lien.'],
 DIAGNOSTIC_MESSAGERIE:['Le serveur de messagerie a accepté ce mail. Vérifier les indésirables et la quarantaine.','Vérifier le destinataire et la situation du dossier avant toute nouvelle émission.'],
 CONSULTER_PREUVE:['La réception a été vérifiée. Cela ne prouve pas la lecture.','Consulter le détail de la vérification.'],
 DOSSIER_OBSOLETE:['Ce message n’est plus d’actualité.','Consulter le dossier courant : aucun renvoi de ce message.'],
 VERIFIER_PRESTATAIRE:['Le résultat doit être rapproché avec le fournisseur.','Ne pas créer de nouvel envoi.'],
 RELANCER_MEME_ENVOI:['Nouvelle tentative possible pour la même opération.','Utiliser la relance existante, avec la même clé et le même contenu.'],
 VERIFIER_DESTINATAIRE:['Vérifier l’adresse et l’anomalie indiquée par le fournisseur.','Aucun renvoi avant correction et contrôle.'],
 VERIFIER_ANCIEN_ENVOI:['Un autre circuit a pu envoyer le message.','Vérifier l’historique avant toute émission.'],
};
export function dossierDiagnostic(result){
 if(!result?.ok)return {title:'Message introuvable',instructions:['Vérifier le dossier.'],autoSend:false};
 return {title:statuses[result.etat]??'Statut à vérifier',recipient:result.destinataire,
  acceptedAt:result.accepte_le,deliveredAt:result.remis_le,transportCheckedAt:result.verifie_transport_le,
  verifiedAt:result.reception_verifiee_le,
  instructions:actions[result.action]??['Consulter le circuit de suivi prévu. Aucun renvoi automatique.'],
  autoSend:false};
}
