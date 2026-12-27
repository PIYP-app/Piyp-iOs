# Piyp

Your photos, on your iPhone and on your own storage. Piyp replaces the Photos app and backs up your
originals to a kDrive or any other WebDAV server, without an iCloud subscription.

The app is written in Swift and has no external dependency. It follows the
[Flutter version](https://github.com/PIYP-app/piyp). Its interface is in French.

## What it does

- **Photos**: your whole library by month, pinch to zoom, and a viewer with Live Photos, HDR, videos,
  favourites, sharing, deletion and capture details.
- **Photos on the server**: the ones that are no longer on the iPhone stay in the library and on the map.
  Only their thumbnail is read. The original is downloaded when you open it.
- **Collections**: albums, favourites, and photos sorted by kind (videos, selfies, screenshots...). Albums
  mix photos of the iPhone and of the server. The albums of the Photos app show up too, and can be copied.
- **Trips**: photos taken over several days, more than 100 km from home. Home is where you take photos on the
  most days of the year. This is worked out on the iPhone.
- **Search**: things ("plage", "voiture"), cities, countries, months, years, kinds of photos, albums and named
  people, alone or together ("plage Nice 2024"). Words are in French. The photos are analyzed on the iPhone.
- **Trash**: a photo deleted from the server goes to the trash of Piyp, on that server. You can restore it,
  or delete it for good.
- **Free space**: removes from the iPhone the photos whose copy on the server has been read back and compared.
- **Places**: photos with a location, on a map.
- **People** (iOS 27), in *Collections*: the photos of the server by person, from their thumbnails. You can name people and merge
  those that iOS took for two. Faces and names stay on the iPhone, so reinstalling the app starts again.
- **Animals**, in *Collections*: photos of cats and dogs. Name yours on a few of them, and Piyp suggests the ones that
  look alike. You confirm. iOS recognises no other animal, and names stay on the iPhone.
- **With or without the photos of the iPhone**: the app works with the storage alone. It only asks for
  access to the photo library when you tap *Afficher les photos de cet iPhone*.
- **Backup**: sends the originals (including RAW files, the video of Live Photos and the edited version) to
  `Piyp/YYYY/MM/`. It continues when you leave the app. If you turn it on, it also runs by itself while the
  iPhone charges, or when you open the app.

## Run the app

You need Xcode 26 or later, and an iPhone with iOS 26. Grouping faces needs Xcode 27 and iOS 27.

1. Open `Piyp.xcodeproj`.
2. In *Signing & Capabilities*, choose your team.
3. Connect the iPhone and run.

## Send it to TestFlight, without a Mac

The [TestFlight](.github/workflows/testflight.yml) workflow builds, signs and uploads the app from GitHub.

1. On [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list), create the
   explicit App ID `app.piyp.ios`. The team must be the one of the project, `H3XQMYT5R6`.
2. In [App Store Connect](https://appstoreconnect.apple.com/apps), create an iOS app with that identifier.
3. In *Users and Access > Integrations > App Store Connect API*, create a team key with the Admin role,
   which signing managed by Apple requires.
4. In the Actions secrets of the repository, add `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY` (the
   whole content of the `.p8` file). Never put this key anywhere else.
5. In the *Actions* tab, run *TestFlight* from `main`.
6. In the *TestFlight* tab of the app, create an internal testing group and add yourself.

## Connect a kDrive

1. Find the ID of the kDrive: it is the number after `/drive/` in its web address.
2. Create an application password in your Infomaniak account.
3. Tap *Connecter un stockage* and enter the ID, your email and that password.
4. Choose the folder that already contains your photos, if there is one. Piyp only
   changes it when you delete or restore a photo.
5. Choose the name and the place of the working folder, `Piyp` by default. It holds the thumbnails and the
   backups. You can rename or move it later in the *Sauvegarde* tab. The paths below use the default name.

WebDAV is not available with
[some kSuite plans](https://www.infomaniak.com/fr/support/faq/2409/se-connecter-a-kdrive-par-webdav).

## What the backup guarantees, and its limits

- Piyp never deletes anything during a backup, neither on the iPhone nor on the server.
- A file is sent under a temporary name, then renamed once its size has been checked. WebDAV gives no
  hash of the content, so only the size is verified.
- The name contains a hash of the content, so reinstalling the app does not create duplicates.
- Nothing is saved by itself until you turn on *Sauvegarde automatique*. iOS then picks the time while the
  iPhone charges, and may skip a night.
- When the network drops, the backup waits up to five minutes and goes on. After an interruption, the
  next backup only sends what is missing.
- A photo that keeps failing goes to the end of the queue, so it does not block the others.
- With automatic backup on, a notification warns you when no backup has succeeded for 7 days.
- WebDAV cannot resume an upload: an interrupted video starts again from zero.
- A photo deleted from the iPhone stays on the server, unless you choose to delete it from both.
- A photo of the iPhone that is already in an added folder, byte for byte, is not sent again. Its only
  remote copy is then in that folder: do not empty it.

## How space is freed on the iPhone

*Sauvegarde > Libérer de l'espace sur l'iPhone* works in two steps, and only when you ask for it:

1. **Verify**: for each saved photo, Piyp exports the original again, downloads its copy and compares their
   SHA-256. This uses as much data as the photos weigh. You can stop at any time and keep what is verified.
2. **Delete**: Piyp checks that the copies are still in place, then iOS asks you to confirm. The photos stay
   30 days in *Recently Deleted*. Only emptying it in Apple's Photos app gives the space back sooner.

What stays on the iPhone: the last month (you can change that), favourites, bursts (the backup only sends one
photo of a burst), photos changed since their backup, and those whose copy is missing or different.

With iCloud Photos turned on, a photo deleted from the iPhone also disappears from iCloud and from your other
devices. That is how iOS works, and no app can avoid it.

## How deletion works

Infomaniak does not document whether its own trash keeps what a WebDAV client deletes, so Piyp does not
count on it. Deleting a photo only moves its files to `Piyp/_trash/<id>/`, next to a `<id>.json` file that
says where they were. Restoring moves them back, and never replaces a file that took their place.

Nothing leaves this trash by itself: it uses space on the server until you empty it, in *Sauvegarde >
Corbeille*. That is the only place where Piyp deletes photos from the server for good. Deleting from the
server is not possible while a backup is running.

## Where albums live

Albums and favourites are saved on the iPhone, then copied to `Piyp/_collections/`, so they survive the app and
are the same on every iPhone. Each group of changes is a small `.json` file that never changes. When there are
more than 40 of them, Piyp writes one that replaces them, then deletes the others. Every change carries its
time, and the latest one wins.

An album holds references, not copies: deleting an album deletes no photo. A photo is found by its
identifier, or by its date and dimensions once a new iPhone has given it another one.

Favourites of the iPhone are those of iOS. Piyp also copies the ones whose photo is already on the server, so
that they stay favourites after the photo has left the iPhone.

Selfies, portraits, panoramas, slow motion, time-lapses and screenshots are known by iOS, not by the file. The
backup now writes them to the index. For a photo saved before that, they are lost once it leaves the iPhone.

## How thumbnails load

There is no server in between. During a backup, the iPhone writes to `Piyp/_index/`, in groups of 128
photos:

- `<id>.thumbs`: the thumbnails, one after the other;
- `<id>.json`: date, place, dimensions, paths, and the position of each thumbnail.

These files never change afterwards. A photo that is deleted gets a newer entry without any file. When it opens, the app lists the folder and only reads the `.json`
files it does not know. While you scroll, it reads 32 thumbnails per request (`Range`), then keeps them in
a cache. If the server ignores `Range`, it reads the whole pack.

### Photos already on the server

In the *Sauvegarde* tab, you can add folders filled by another app. Their photos show up at once, sorted
by the date in their name or by their modification date. The first time a photo comes on screen, the app
downloads it, reads its real date and place, and makes its thumbnail. The thumbnail goes to `_index`, so
this download only happens once. The app can also do it in advance, on request or while charging. Videos
are read in parts.

## How search works

Nothing happens until you open the search for the first time. Then, while the app is open:

- **Things**: the Vision framework of iOS looks at each thumbnail, on the iPhone, and gives it labels among 1303.
  `PhotoVocabulary` holds the French words for each of them. On cellular, thumbnails that are not on the iPhone yet
  wait for Wi-Fi, unless you allowed cellular data. A photo of the server without a thumbnail can only be found by
  its date, its place or its album.
- **Places**: Piyp looks for the nearest city in a list of 139,000 that it ships. No coordinate leaves the iPhone. Large
  cities reach further than small ones. Close to a border or in a suburb, the answer may be the town next door.

The labels stay on the iPhone, in `Analysis/findings.jsonl`. They are made again after a reinstall.

The list, `Piyp/Places/cities.tsv`, comes from [GeoNames](https://www.geonames.org) through
[i18n-cities](https://www.npmjs.com/package/i18n-cities), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
`Scripts/make-cities.mjs` turned it into a smaller format, with French names.

## How animals get their name

The analysis used by the search also looks for cats and dogs (`RecognizeAnimalsRequest`), and keeps a feature print
of each one. iOS can group people by face, but not animals. So Piyp compares the prints: an animal without a name is
suggested for the one whose three closest confirmed pictures look the most like it, once what all cats (or dogs) have
in common is left out. Nothing gets a name without
your answer, and a refusal is remembered. Two animals of the same breed and colour will be mixed up in the suggestions.

Names are in `Animals/names.json`, on the iPhone only.

## Code

| Folder | Role |
| --- | --- |
| `PiypCore` | Swift package without interface: WebDAV, index and thumbnails, naming, history. `swift test --package-path PiypCore` |
| `Piyp/Library`, `Piyp/Viewer`, `Piyp/Places` | Library, viewer, map |
| `Piyp/Collections` | Albums, favourites and media types |
| `Piyp/Analysis` | The single pass that looks at every photo |
| `Piyp/Search` | Search by words |
| `Piyp/Remote` | Photos of the server: thumbnails, originals, streamed videos |
| `Piyp/Animals` | Cats and dogs, and their names |
| `Piyp/People` | People, and a trial that compares thumbnails with originals |
| `Piyp/Backup` | Export of the originals, backup engine, background tasks, connection |

To add another kind of storage, implement `RemoteStore`.
