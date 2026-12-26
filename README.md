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
- **Places**: photos with a location, on a map.
- **With or without the photos of the iPhone**: the app works with the storage alone. It only asks for
  access to the photo library when you tap *Afficher les photos de cet iPhone*.
- **Backup**: sends the originals (including RAW files, the video of Live Photos and the edited version) to
  `Piyp/YYYY/MM/`. It continues when you leave the app, and can run while charging if you turn that on.

## Run the app

You need Xcode 26 or later, and an iPhone with iOS 26. The trial that groups faces needs Xcode 27 and iOS 27.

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
4. Choose the folder that already contains your photos, if there is one. Piyp only reads it.
5. Choose the name and the place of the working folder, `Piyp` by default. It holds the thumbnails and the
   backups. You can rename or move it later in the *Sauvegarde* tab. The paths below use the default name.

WebDAV is not available with
[some kSuite plans](https://www.infomaniak.com/fr/support/faq/2409/se-connecter-a-kdrive-par-webdav).

## What the backup guarantees, and its limits

- Piyp never deletes anything during a backup, neither on the iPhone nor on the server.
- A file is sent under a temporary name, then renamed once its size has been checked. WebDAV gives no
  hash of the content, so only the size is verified.
- The name contains a hash of the content, so reinstalling the app does not create duplicates.
- WebDAV cannot resume an upload: an interrupted video starts again from zero.
- A photo deleted from the iPhone stays on the server, and so in Piyp. For now, delete it from kDrive to
  remove it from the server.
- A photo of the iPhone that is already in an added folder, byte for byte, is not sent again. Its only
  remote copy is then in that folder: do not empty it.

## How thumbnails load

There is no server in between. During a backup, the iPhone writes to `Piyp/_index/`, in groups of 128
photos:

- `<id>.thumbs`: the thumbnails, one after the other;
- `<id>.json`: date, place, dimensions, paths, and the position of each thumbnail.

These files never change afterwards. When it opens, the app lists the folder and only reads the `.json`
files it does not know. While you scroll, it reads 32 thumbnails per request (`Range`), then keeps them in
a cache. If the server ignores `Range`, it reads the whole pack.

### Photos already on the server

In the *Sauvegarde* tab, you can add folders filled by another app. Their photos show up at once, sorted
by the date in their name or by their modification date. The first time a photo comes on screen, the app
downloads it, reads its real date and place, and makes its thumbnail. The thumbnail goes to `_index`, so
this download only happens once. The app can also do it in advance, on request or while charging. Videos
are read in parts.

## Code

| Folder | Role |
| --- | --- |
| `PiypCore` | Swift package without interface: WebDAV, index and thumbnails, naming, history. `swift test --package-path PiypCore` |
| `Piyp/Library`, `Piyp/Viewer`, `Piyp/Places` | Library, viewer, map |
| `Piyp/Remote` | Photos of the server: thumbnails, originals, streamed videos |
| `Piyp/People` | Trial: are the thumbnails enough to group photos by person? |
| `Piyp/Backup` | Export of the originals, backup engine, background tasks, connection |

To add another kind of storage, implement `RemoteStore`.
