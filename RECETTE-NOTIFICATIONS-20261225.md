# Notifications HelixCar — Web, étape 1

## Périmètre

Cloche commune aux espaces client, professionnel et administration. Compteur exact des notifications non lues, historique paginé, ouverture du dossier après contrôle des droits et « Tout marquer comme lu ». Vue vide utile « Vous êtes à jour » dans les trois espaces, avec raccourci adapté. Accueil réel et unique lors de la création du numéro client permanent ou de l'activation partenaire ; pas de notification fictive aux comptes existants. Mise à jour à l'ouverture, sur signaux de synchronisation et par contrôle périodique lorsque la page est visible. L'état lu est propre au compte et à l'espace, jamais partagé entre utilisateurs.

| Espace | Événements de cette étape |
|---|---|
| Client | Devis envoyé, prestation planifiée après attribution, départ, prestation terminée |
| Professionnel | Mission attribuée (sélection ou attribution directe), prestation validée |
| Admin | Nouvelle candidature, paiement confirmé, mission à valider |

Les événements sont enregistrés en SQL dans la transaction métier. Une attribution obtenue à la fois par candidature retenue et par mise à jour de la mission produit un seul événement. Pas d'envoi d'e-mail ni de push, pas de réutilisation ou de relance de l'ancien journal, pas de lecture historique automatique.

## Sécurité et activation

La migration `20261225201000_notifications_privees.sql` crée une table indépendante, protégée par les politiques RLS et le droit de mise à jour limité à la colonne de lecture. Les identifiants sont obtenus depuis les comptes du serveur ; aucun nom, adresse, contact, immatriculation ou photo n'est enregistré dans les événements. Un partenaire bloqué ou dont l'attribution a été retirée perd l'accès. Les liens ouvrent les dossiers par les chemins sécurisés déjà présents.

`private.hc_notifications_configuration.recette_seule` est à vrai par défaut afin de ne générer que les événements des recettes identifiées ; les autres partenaires et clients sont exclus, y compris si une candidature erronée venait à être inscrite. L'activation générale n'a pas été effectuée. Le 25 décembre à la demande de Darim, la migration a été appliquée dans la base partagée en **mode recette uniquement**. Vérifications : mode `recette_seule = true`, RLS activée, insertion et modification du contenu interdites aux comptes, marquage seul autorisé. Un seul événement d'attribution ciblé a été enregistré pour la mission QA HC-2026-0035 et le compte Aya ; l'horaire de départ (22h21) et la mission restent inchangés. Aucun événement historique n'a été rejoué en masse, aucun envoi réel.

## Vérification

- `node tests/t_notifications_espaces.cjs` : 39 assertions PostgreSQL local PGlite réussies, avec déclencheurs réels et politiques RLS ; vérification des trois espaces, des doublons, des comptes différents, de la lecture persistante, des interdictions INSERT/DELETE/UPDATE de contenu, du mode recette et de la réattribution.
- `tests/t_notifications_espaces_ui.cjs` : navigateur Chromium local, Dashboard réel avec backend simulé et réseau externe coupé, 390 et 1280 px ; compteur, liste, marquage, liens, isolation après changement de rôle/compte, état vide et raccourci, accueil unique, état indisponible et déconnexion vérifiés.
- `tests/t_synchronisation_espaces.js` : suite de synchronisation existante réussie.

La disponibilité et l'unique notification non lue d'Aya ont été vérifiées dans la base hébergée ; la lecture côté iPhone reste à constater avec l'utilisateur. Les notifications natives iOS/Android ne sont pas validées par ces tests.

## Étape suivante

Rappels H-1 basés sur les dates de rendez-vous en Europe/Paris, recalculés après report et annulés si le rendez-vous est annulé ; traiter aussi stockage/remise de clés et planning admin. Ajouter ensuite le transport push opt-in (iOS puis Android), sans détails identifiants sur l'écran verrouillé, avec suivi d'envoi indépendant de l'état lu. Aucun service push, abonnement ou envoi réel activé ici.
