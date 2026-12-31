# HelixCar V58 — intégration de recette exclusivement

Branche de travail PR6, sans mise en production. Le suivi des mails de recette affiche la remise par le serveur distinctement de la preuve en boîte et permet le diagnostic depuis l'historique sans ajouter d'alerte globale.

Les modules annulations et contrats sont inertes sur les domaines hébergés : ils n'interagissent qu'avec un transport injecté en loopback et des dossiers fictifs, sans paiement, signature réelle, notification ni pièce personnelle. Les fichiers SQL de `recette/v58` sont des candidats de conception et ne font pas partie des migrations déployables. Ne pas les appliquer à Supabase partagé. Le schéma QA de production n'accepte que deux types de mails et un destinataire de test ; une file transactionnelle séparée et les adaptateurs vérifiés sont encore requis pour activer les 88 modèles.

Les contrôles locaux couvrent le vrai code du tableau de bord, les entrées devis et partenaire, les trois espaces, les 40/80/100 % fictifs, les contrats et la reprise de demandes avec le RPC de création réel exécuté sur tables synthétiques. Le parrainage a besoin de ses migrations préalables, d'une recette isolée et du raccordement des remboursements au webhook serveur. Aucun bonus ni dette réelle n'est appliqué par ce lot.

Les fichiers privés, documents réels, secrets, captures de comptes et adresses de test personnelles ne sont pas inclus.
