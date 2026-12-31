# HelixCar — parrainage personnel, recette intégrée (non déployée)

## Cause et correction
Le formulaire V42 conserve les codes courts `HC0000` dans `clients.parraine_par`, mais le résolveur de devis du 25/12 ne cherchait que les invitations serveur à 12 caractères hexadécimaux. Le candidat de migration rétablit ce parcours avec une preuve privée du dossier de saisie, du compte propriétaire du code et du compte filleul, tous deux liés à des comptes Auth dont l'adresse est confirmée. L'attribution ne dépend pas d'un nom, d'une adresse déclarée dans un formulaire ni d'une référence fabriquée côté navigateur. Un code numérique historique est normalisé sans modifier les références de demande. La demande compte antérieure peut porter un unique code explicite ; deux codes différents bloquent le choix.

- Pas de reprise, crédit, débit, prix modifié ni nouveau lien lors de l'installation. Un ancien devis déjà généré reste inchangé.
- Un lien par filleul, même pour plusieurs métiers, réutilise le moteur de deux droits de 10 % du 25/12. Inviter plusieurs filleuls distincts via le même code reste possible.
- Le bonus de +200 points au parrain exige un devis accepté, payé, à la version actuelle et toutes les missions explicitement reliées à ce devis terminées. Une mission annulée ou un remboursement total/partiel retire le bonus au plus une fois ; une remise parrain déjà réservée/consommée passe en contrôle et n'autorise aucun prélèvement. Le crédit de fidélité normal du client reste indépendant.
- L'invitation longue serveur reste utilisable ; une ancienne ligne anonyme non vérifiée n'est jamais promue en preuve par un appel direct au validateur.
- Lecture optionnelle du premier code attribué au compte confirmé, sans paramètre ni autre information. Les écrans existants sont conservés : ligne de code et bouton de copie dans la carte fidélité, remplissage éditable du champ existant dans la demande ouverte via un lien. Le lien ne déclenche ni création de compte ni envoi. Brouillon et code déjà saisi sont prioritaires. Le lien de partage est construit uniquement sur une origine HelixCar connue ; sur une origine inconnue, seul le code reste affichable.

## Livrables à fusionner séparément (branche de recette uniquement)
- `migration-candidate.sql` : SQL additionnel après `20261225132912_parrainage_avantages_serveur.sql`, `20261225133903_parrainage_code_devis_integration.sql` et la normalisation `20261230190132_hc_normaliser_codes_parrainage_compte.sql`. Ce n'est pas une migration installée.
- `personal-code-read.sql` : fonction lecture du code personnel (à installer avec le moteur, pas seule).
- `dashboard-fidelite.patch` et `index-parrainage-lien.patch` : patches indépendants sur la base de recette PR6 du 30/12, changements ciblés.
- `test-personal.cjs` et `test-share.cjs` : test SQL PGlite isolé et exécution des vraies fonctions navigateur. Tous les exemples sont fictifs, aucune adresse réelle ni identifiant de compte réel.

Les sources de référence locales sont les fichiers de la branche PR6, commit 66288e34c5665623f530d4ee26d1b39b3f6c262e. Les copies complètes dans `source/` et `patched/` servent au test local : ne pas les republier comme nouvelles copies du site. Appliquer les deux patches sur les fichiers existants, conserver les autres modifications en cours.

## Recette
Lancer `node test-personal.cjs` et `node test-share.cjs` depuis ce dossier. Le premier utilise PGlite local déjà installé, une base éphémère avec données fictives, les deux migrations originales et le candidat. Le second exécute les fonctions extraites des fichiers HTML patchés (VM locale, faux RPC et clipboard). Aucun réseau, aucun paiement, aucun e-mail. Les 13 groupes SQL et les deux groupes UI passent ; les 19 groupes historiques séparés du moteur d'origine passent également.

## Garde avant activation
La lecture des métadonnées confirme que les deux migrations du 25/12 ne sont pas encore installées sur la base partagée. Ne pas exécuter ce candidat en production ni activer depuis un simple aperçu pointant vers cette base. Vérifier l'ensemble des migrations, les droits réels et une recette isolée : Auth vérifiée, création de compte/demande, génération et PDF du devis, confirmation paiement test, validation admin, points et e-mails. Contrôler que les missions créées portent un `devis_source_id` exact ; les anciennes missions non rattachées n'établissent pas de preuve de bonus.

Attention : le webhook Stripe hérité ne traite actuellement que les confirmations de paiement, pas un événement de remboursement. Les tests de retrait du bonus simulent un état de remboursement validé côté serveur. Avant d'annoncer le retrait automatique en production, raccorder les événements de remboursement authentifiés et vérifier leur rattachement à la session/devis et leur montant cumulé, les replays et les événements hors ordre. Un remboursement simulé ne constitue pas un remboursement réel.
