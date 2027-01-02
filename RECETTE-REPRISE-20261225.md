# HelixCar — reprise du 25 décembre 2026

Référence de départ : PR 6, révision `07e2b37`. Le développement conserve la branche PR 6 et la préversion Vercel. Pas de fusion ni déploiement en production pour cette recette. Le dernier rapport complet du 18 novembre recensait 5 258 contrôles réussis et 97 échecs (19 suites) ; il faut distinguer tests obsolètes et défauts réellement reproductibles.

## Lots et critères de recette

| Lot | État observé au départ | Résultat attendu / vérification |
|---|---|---|
| Parrainage | Formulaire et insertion existants ; confirmation affichée avant réponse serveur ; EmailJS ancien. | Sauvegarde confirmée avant succès, absence de doublon, code et avantages contrôlés côté serveur, échecs d’envoi explicites, historique admin, règles commerciales validées. |
| Notifications dans les espaces | Badge des nouvelles demandes admin et notifications partielles ; pas de centre commun identifié dans le code examiné. | Cloche avec compteur, toutes/non lues, tout marquer lu, chronologie et lien vers le bon dossier. Événements et visibilité distincts pour admin, client et convoyeur. Pas de doublon ; état lu conservé après actualisation. |
| E-mails / OVH / Resend | Plusieurs fonctions Resend existent ; d’autres envois utilisent EmailJS. La réception réelle et la délivrabilité ne sont pas établies. | Vérifier les réglages DNS d’envoi (SPF, DKIM, DMARC), domaine expéditeur et événements prestataire. Recette sur boîte autorisée : envoi, réception, spam, refus et journal. Ne pas annoncer les spams résolus sans preuve. |
| États des lieux et lettre de voiture | Écrans, contrôles et documents privés existants ; tests locaux disponibles. | Vérifier déclenchement de l’e-mail au bon stade, bon destinataire, document correct, lien à accès contrôlé, échec traité et absence de doublon. |
| Calendrier et rappels | Planning HelixCar existant ; pas de rappel à H-1 identifié. | Agenda fusionnant toutes les missions HelixCar et HelixDrive, dates/heures et statuts distincts, affichage clair des collectes, réceptions et sorties de stockage. Rappel H-1 recalculé en cas de déplacement/annulation, fuseau Europe/Paris, aucun envoi en double. Canal à confirmer. |
| HelixDrive | Aucun module portant ce nom identifié dans la révision examinée. | Une page de demande simple ; devis dans la liste admin actuelle avec label HelixDrive ; client accepte, administrateur appelle et confirme date/heure, mission entre au planning. Paiement espèces exclusivement, pas de débit en ligne, sous réserve de confirmation du parcours. |
| Notations selon le poste | Barème unique côté interface et serveur (dont état du véhicule pour toutes les prestations). | Critères pertinents au poste, note sur 20 recalculée côté serveur, pas de critère véhicule pour un poste sans conduite, historique et statistiques conservés. Ne pas modifier le barème historique sans décision. |
| Sécurité session / Face ID | Aucun dispositif WebAuthn/passkey ni expiration d’inactivité de 15 minutes identifié dans le code examiné. | Authentification biométrique compatible appareil/navigateur pour le propriétaire, méthode de récupération ; expiration réelle après 15 minutes inactives, y compris arrière-plan, verrouillage des requêtes et reconnexion. Préciser périmètre client/admin et appareils. |
| Contrats client et candidat | Documents HTML existants pour CGV et contrat convoyeur. | Modèles fournis/validés par l’utilisateur, version associée au bon dossier, statut envoyé/consulté/signé si requis, preuve et historique, destinataires exacts ; aucune transmission réelle sans accord. |
| Virement Qonto | Aucun module Qonto identifié ; aucun virement réel vérifié. | Vérifier API et compte, préparation du bénéficiaire, montant exact, prévention des doublons, statut final et rapprochement ; le propriétaire confirme le virement dans le flux sécurisé de la banque. Pas de test avec argent réel. Préciser le sens du flux (règlement des partenaires ou autre). |
| QR carte de visite | Destination non définie. | QR vers le lien d’avis validé (ex. fiche publique de l’entreprise) ; scan testé sur iPhone/Android ; visuel imprimable et URL de secours. |

## Ordre conseillé
1. Corriger la fiabilité du parrainage et définir les événements du centre de notifications.
2. Vérifier les e-mails et les documents, puis agenda/rappels (le centre de notifications fournit les événements).
3. Ajouter HelixDrive, son circuit de devis espèces et son agenda ; traiter les notations par métier.
4. Authentification/session et contrats : définir modèles et périmètre, vérifier fonctionnalité et sécurité en isolation.
5. Qonto et QR : valider intégration/destination. Aucune action bancaire finale automatisée.

Pour chaque lot : test local de refus et succès, interface mobile/ordinateur, cohérence des trois rôles, preuve de réception si e-mail, pas de données réelles ni paiement réel. Une préversion Vercel n'est pas isolée de la base tant que la configuration Supabase n'a pas été vérifiée et séparée.

## Décision de parrainage validée le 25 décembre

- Filleul : 10 % sur sa première prestation et points habituels. Parrain : 10 % sur la prestation suivante et **200 points bonus**, seulement si la première prestation du filleul est payée, entièrement terminée et validée par HelixCar. Aucun bonus sur une prestation annulée/remboursée ; retrait unique des 200 points en cas de remboursement même partiel après crédit. Ne pas débiter automatiquement une remise parrain déjà consommée : état à contrôler.
- La migration `20261225132912_parrainage_avantages_serveur.sql` prépare l'attribution vérifiée entre deux comptes, le registre du bonus, les droits et la réservation de remise de 10 % au centime sur devis non envoyé. Elle n'a pas été appliquée sur la base de production ; aucun ancien parrainage n'est crédité rétroactivement.
- À relier avant activation commerciale : génération sûre des codes, validation des comptes dans l'interface, appel de la RPC de remise dans la création/modification des devis, affichage brut/remise/net dans admin, client, PDF et e-mails, recette complète avec comptes fictifs isolés. Le formulaire actuel ne doit pas être pris pour preuve d'attribution automatique.

### Raccordement préparé sur PR 6

- Migration complémentaire `20261225133903_parrainage_code_devis_integration.sql` : code unique créé côté serveur, validation de la demande, association au compte confirmé, génération atomique du devis et réservation de la remise. Une remise filleul déjà réservée sur un devis bloque un autre devis incompatible.
- Interface admin et détail client : brut, remise, TTC ; PDF client réel et corps d'e-mail cohérents avec le prix figé. Stripe simulé : le prix net est le seul montant payable ; remise invalidée = nouvelle session refusée.
- Recette isolée : 19 scénarios PostgreSQL émulés, 8 scénarios formulaire, 2 tailles d'écran sur navigateur, 14 scénarios Stripe simulé, 87 scénarios devis sécurisé, extraction de 2 PDF et simulation e-mail/consultation. Aucun envoi réel, aucun paiement réel.
- Limite : la préversion et la production partagent la base Supabase. Les deux migrations et les fonctions Edge modifiées restent à appliquer ensemble dans un environnement isolé ou lors d'une activation expressément autorisée. Le formulaire de la nouvelle préversion ne peut pas enregistrer un nouveau parrainage tant que le moteur n'est pas activé. Pas de fusion ni de migration de production. La délivrabilité et la réception réelle des e-mails restent non vérifiées.
