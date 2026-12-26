# Piyp

Tes photos, sur ton iPhone et sur ton propre stockage. Piyp remplace l'app Photos et sauvegarde les
originaux sur un kDrive ou sur n'importe quel serveur WebDAV, sans abonnement iCloud.

L'app est écrite en Swift et n'a aucune dépendance externe. Elle succède à la
[version Flutter](https://github.com/PIYP-app/piyp).

## Ce qu'elle fait

- **Photos** : toute la photothèque par mois, zoom à deux doigts, visionneuse avec Live Photos, HDR et
  vidéos, favoris, partage, suppression, informations de prise de vue.
- **Lieux** : les photos géolocalisées sur une carte.
- **Sauvegarde** : envoi des originaux (RAW, vidéo des Live Photos et version retouchée compris) dans
  `Piyp/AAAA/MM/`. Elle continue quand on quitte l'app, et peut tourner pendant la charge.

## Lancer l'app

Il faut Xcode 26 ou plus récent, et un iPhone sous iOS 26.

1. Ouvre `Piyp.xcodeproj`.
2. Dans *Signing & Capabilities*, choisis ton équipe.
3. Branche l'iPhone et lance.

## Connecter un kDrive

1. Repère l'ID du kDrive : c'est le nombre après `/drive/` dans son adresse web.
2. Crée un mot de passe d'application dans ton compte Infomaniak.
3. Dans l'onglet *Sauvegarde*, entre l'ID, ton e-mail et ce mot de passe, puis choisis un dossier.

Le WebDAV n'est pas disponible avec
[certaines offres kSuite](https://www.infomaniak.com/fr/support/faq/2409/se-connecter-a-kdrive-par-webdav).

## Garanties et limites de la sauvegarde

- Piyp ne supprime jamais rien pendant une sauvegarde, ni sur l'iPhone ni sur le serveur.
- Un fichier est envoyé sous un nom temporaire, puis renommé une fois sa taille vérifiée. WebDAV ne
  fournit pas d'empreinte du contenu, donc la vérification porte sur la taille.
- Le nom contient une empreinte du contenu : réinstaller l'app ne crée pas de doublons.
- WebDAV ne sait pas reprendre un envoi : une vidéo interrompue repart de zéro.
- Les photos qui ne sont plus sur l'iPhone ne sont pas encore consultables depuis le serveur.

## Code

| Dossier | Rôle |
| --- | --- |
| `PiypCore` | Paquet Swift sans interface : WebDAV, nommage, historique. `swift test --package-path PiypCore` |
| `Piyp/Library`, `Piyp/Viewer`, `Piyp/Places` | Photothèque, visionneuse, carte |
| `Piyp/Backup` | Export des originaux, moteur de sauvegarde, tâches de fond, connexion |

Pour ajouter un autre stockage, il suffit d'implémenter `RemoteStore`.
