# V51 — retouches et recette e-mails HelixCar
71 modèles ; 62 rendus Resend génériques et 9 procédures spécialisées. Tests locaux : registre, état, relance, refus d'envoi en production par défaut, données fictives. Les modèles V50 restent disponibles pour comparaison.
- Devis initial / actualisé : PDF exact joint, lien sécurisé de la version figée. Devis expiré : nouvelle demande depuis l'espace.
- Candidatures : liste d'attente réelle quand la capacité est atteinte, distincte d'un refus définitif. Ne pas annoncer une conservation sans base valable ni motif fictif.
- Annulation : textes client et partenaire distincts, chaleureux.
- Rappels : calcul d'heures calendaires H48/H24 ; H3/H30 ou immédiat pour attribution tardive. Réexamen de mission, version de rendez-vous, affectation, annulation et démarrage avant envoi. H48/H24 avec clause validée uniquement ; rappel neutre autrement. Ne pas appliquer rétroactivement des clauses.
- Adresse de remise déjà confirmée dans le flux stockage : 12 rue de l’Université, 93160 Noisy-le-Grand ; seulement après devis accepté et paiement confirmé, selon dépôt/retrait choisis.
- Rappel kilométrique 1€/km excédentaire effectivement injustifié et exclusion grave/répétée : proposition contractuelle, non activée. Contrôle contradictoire et contrat signé nécessaires ; aucun débit automatique.
- Contrats : information avant acceptation, copie cliente versionnée et figée, contrat partenaire à signer avant première mission, copie signée. Aucun mail « signé » sans preuve serveur. Les anciens HTML de contrats simulent la signature sans persistance; ne pas les réactiver. Les nouveaux projets sont des documents privés de travail non signables, à valider avant publication.

Deux mails de diagnostics (confirmation et devis fictif PDF) envoyés à l'adresse QA autorisée le 30/12/2026, reçus dans la boîte de réception avec SPF/DKIM/DMARC PASS et webhook livré ; aucun envoi à un client réel. DMARC p=none ajouté chez OVH, vérifié Google/Cloudflare ; ne pas passer à quarantine/reject sans contrôle préalable. Le devis test n'est pas un devis métier ni une signature réelle.

Le nouveau catalogue et le planificateur sont des composants préparés, pas encore tous raccordés aux événements réels. Ne pas appliquer intention/outbox-local sur la base partagée, ne pas lancer de cron réel, ne pas modifier la configuration Auth globale ou les anciennes opérations ni envoyer en masse sans recette de chaque famille et activation contrôlée.
