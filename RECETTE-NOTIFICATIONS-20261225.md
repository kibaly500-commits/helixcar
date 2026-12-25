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

`private.hc_notifications_configuration.recette_seule` est à vrai par défaut afin de ne générer que les événements des recettes identifiées ; les autres partenaires et clients sont exclus, y compris si une candidature erronée venait à être inscrite. L'activation générale n'a pas été effectuée. Cette migration est à appliquer d'abord dans une base de préproduction isolée, ou dans la base partagée seulement après autorisation précise du mode recette. Aucun événement antérieur n'est recréé.

## Vérification

- `node tests/t_notifications_espaces.cjs` : 39 assertions PostgreSQL local PGlite réussies, avec déclencheurs réels et politiques RLS ; vérification des trois espaces, des doublons, des comptes différents, de la lecture persistante, des interdictions INSERT/DELETE/UPDATE de contenu, du mode recette et de la réattribution.
- `tests/t_notifications_espaces_ui.cjs` : navigateur Chromium local, Dashboard réel avec backend simulé et réseau externe coupé, 390 et 1280 px ; compteur, liste, marquage, liens, isolation après changement de rôle/compte, état vide et raccourci, accueil unique, état indisponible et déconnexion vérifiés.
- `tests/t_synchronisation_espaces.js` : suite de synchronisation existante réussie.

La recette connectée à Supabase hébergé et les notifications natives iOS/Android ne sont pas validées par ces tests locaux.

## Étape suivante

Rappels H-1 basés sur les dates de rendez-vous en Europe/Paris, recalculés après report et annulés si le rendez-vous est annulé ; traiter aussi stockage/remise de clés et planning admin. Ajouter ensuite le transport push opt-in (iOS puis Android), sans détails identifiants sur l'écran verrouillé, avec suivi d'envoi indépendant de l'état lu. Aucun service push, abonnement ou envoi réel activé ici.
