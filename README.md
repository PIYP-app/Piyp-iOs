# Piyp

Tes photos, sur ton iPhone et sur ton propre stockage. Piyp remplace l'app Photos et sauvegarde les
originaux sur un kDrive ou sur n'importe quel serveur WebDAV, sans abonnement iCloud.

L'app est écrite en Swift et n'a aucune dépendance externe. Elle succède à la
[version Flutter](https://github.com/PIYP-app/piyp).

## Ce qu'elle fait

- **Photos** : toute la photothèque par mois, zoom à deux doigts, visionneuse avec Live Photos, HDR et
  vidéos, favoris, partage, suppression, informations de prise de vue.
- **Photos sur le serveur** : celles qui ne sont plus sur l'iPhone restent dans la photothèque et sur la
  carte. Seule leur miniature est lue, l'original se télécharge à l'ouverture.
- **Lieux** : les photos géolocalisées sur une carte.
- **Avec ou sans les photos de l'iPhone** : l'app marche avec le stockage seul. Elle ne demande l'accès à
  la photothèque que si on touche *Afficher les photos de cet iPhone*.
- **Sauvegarde** : envoi des originaux (RAW, vidéo des Live Photos et version retouchée compris) dans
  `Piyp/AAAA/MM/`. Elle continue quand on quitte l'app, et peut tourner pendant la charge si
  on l'active.

## Lancer l'app

Il faut Xcode 26 ou plus récent, et un iPhone sous iOS 26.

1. Ouvre `Piyp.xcodeproj`.
2. Dans *Signing & Capabilities*, choisis ton équipe.
3. Branche l'iPhone et lance.

## Envoyer sur TestFlight, sans Mac

Le workflow [TestFlight](.github/workflows/testflight.yml) compile, signe et envoie l'app depuis GitHub.

1. Sur [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list), crée
   l'App ID explicite `app.piyp.ios`. L'équipe doit être celle du projet, `H3XQMYT5R6`.
2. Dans [App Store Connect](https://appstoreconnect.apple.com/apps), crée une app iOS avec cet identifiant.
3. Dans *Utilisateurs et accès > Intégrations > API App Store Connect*, crée une clé d'équipe avec le
   rôle Admin, nécessaire à la signature gérée par Apple.
4. Dans les secrets Actions du dépôt, ajoute `ASC_KEY_ID`, `ASC_ISSUER_ID` et `ASC_PRIVATE_KEY`
   (le contenu entier du fichier `.p8`). Ne mets cette clé nulle part ailleurs.
5. Dans l'onglet *Actions*, lance *TestFlight* depuis `main`.
6. Dans l'onglet *TestFlight* de l'app, crée un groupe de test interne et ajoute-toi.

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
- Une photo supprimée de l'iPhone reste sur le serveur, donc dans Piyp. L'effacer du serveur se fait
  pour l'instant depuis kDrive.
- Une photo de l'iPhone déjà présente à l'identique dans un dossier ajouté n'est pas renvoyée. Son
  seul exemplaire distant est alors dans ce dossier : ne le vide pas.

## Comment les miniatures se chargent

Il n'y a aucun serveur intermédiaire. Pendant la sauvegarde, l'iPhone écrit dans `Piyp/_index/`, par
groupes de 128 photos :

- `<id>.thumbs` : les miniatures, bout à bout ;
- `<id>.json` : date, lieu, dimensions, chemins, et position de chaque miniature.

Ces fichiers ne changent plus ensuite. À l'ouverture, l'app liste le dossier et ne lit que les `.json`
qu'elle ne connaît pas. Au défilement, elle lit 32 miniatures par requête (`Range`), puis les garde en
cache. Si le serveur ignore `Range`, elle lit le paquet entier.

### Photos déjà sur le serveur

Dans l'onglet *Sauvegarde*, on peut ajouter des dossiers remplis par une autre app. Leurs photos
s'affichent tout de suite, classées par la date de leur nom ou de leur modification. La première fois
qu'une photo passe à l'écran, l'app la télécharge, lit sa vraie date et son lieu, et crée sa
miniature. Celle-ci rejoint `_index`, donc ce téléchargement n'a lieu qu'une fois. L'app peut aussi le
faire d'avance, à la demande ou pendant la charge. Les vidéos sont lues par morceaux.

## Code

| Dossier | Rôle |
| --- | --- |
| `PiypCore` | Paquet Swift sans interface : WebDAV, index et miniatures, nommage, historique. `swift test --package-path PiypCore` |
| `Piyp/Library`, `Piyp/Viewer`, `Piyp/Places` | Photothèque, visionneuse, carte |
| `Piyp/Remote` | Photos du serveur : miniatures, originaux, vidéos en streaming |
| `Piyp/Backup` | Export des originaux, moteur de sauvegarde, tâches de fond, connexion |

Pour ajouter un autre stockage, il suffit d'implémenter `RemoteStore`.
