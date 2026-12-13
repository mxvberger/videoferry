# videoferry

Move videos from Apple Photos to a drive, month by month. Every copy is checked before anything leaves Photos.

![videoferry](docs/screenshot-browse.png)

## What it does

1. Shows your videos by month, with how much space each month takes. Sort by date or by size. Suggestions point at short clips, possible duplicates and the biggest videos.
2. For each video you decide: keep it in Photos, move it to the drive (the circle), or delete it without a copy (the trash). Tick a whole month at once. Favourites can't be deleted without a copy.
3. Review plays the videos one by one: press K to keep, M to move, D to delete.
4. You pick your drive and whose videos these are. videoferry checks that everything fits.
5. It copies each video, downloading it from iCloud if needed, then reads every copy back from the drive and compares it with the original, bit for bit.
6. Only then can you remove the videos from Photos, together with the ones marked for deletion. macOS asks you to confirm. Removed videos stay in Recently Deleted for 30 days.

### The library on the drive

A drive holds one library, for one person or for several:

```
videoferry/2026/2026-08/2026-08-14_183012_IMG_4417.MOV          one person
videoferry/Sam/2026/2026-08/2026-08-14_183012_IMG_4417.MOV      several people, each with their own folder
```

A library for one person can become one for several later; the existing videos move into their owner's folder. The same video in two people's libraries is stored once. Edited videos get their edited version too. Videos stay plain files in plain folders, playable on any device.

Each run leaves a log (`videoferry-manifest-*.csv`) with what Photos knew: date, albums, favourite, place. Thumbnails go into the hidden `.videoferry` folder.

### Watching them again

**Library** (top left) shows the videos on the drive like Photos does: by month, favourites, albums, people, and a map of places. Search by month, album or name. Click a video to watch it, mark it a favourite, share it, or put it back in Photos with its date, place and albums.

The library works without iCloud and without Photos access. With the drive unplugged it still shows every video and thumbnail; plug it in to watch.

- **Check drive** reads every video back and compares it with the fingerprint taken when it was copied. Drives fail slowly; this finds it early.
- **Mirror** copies the library to a second drive and checks every copy. Later runs copy only what's new. The sidebar shows when the mirror is behind.

![Library](docs/screenshot-library.png)

videoferry works only with your own library. Videos in shared iCloud albums are left alone: they don't use your iCloud storage, and removing them would remove them for everyone in the album.

## Install

1. Download `videoferry-<version>.zip` from [Releases](../../releases) and open it.
2. Drag `videoferry` into your Applications folder.
3. Open it. macOS says it can't check the app, because videoferry isn't registered with Apple. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to videoferry. Confirm with your password.

You do steps 3 and 4 once. After that videoferry opens like any app.

Needs macOS 14 Sonoma or newer. Runs on Apple silicon and Intel Macs.

## Privacy

videoferry runs only on your Mac. It sends nothing anywhere. It reads Photos through Apple's own interface (PhotoKit), so the Photos app can stay closed.

## For developers

```
swift build                     # debug build (use Xcode's toolchain: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer)
swift test                      # unit tests: log file, resume, naming, verifier, space checks, library layout, choices
./scripts/build-app.sh          # dist/videoferry.app + zip, universal, ad-hoc signed
.build/debug/Videoferry --snapshot <dir>   # renders every screen with demo data to PNG
.build/debug/Videoferry --selftest <dir> [name]   # copies and verifies 3 real videos into a library, never deletes
.build/debug/Videoferry --librarytest <library> <mirror>   # reads a library, checks it, mirrors it, checks the mirror
.build/debug/Videoferry --playtest photos <png>   # opens a real video in the preview player offscreen
.build/debug/Videoferry --clicktest        # clicks the browse screen offscreen: circles, months, player
```

Pushing a tag `v*` builds the app on GitHub Actions and attaches the zip to a release.

`cli/videoferry.py` is the same engine as a command-line tool (uses [osxphotos](https://github.com/RhetTbull/osxphotos), run with [uv](https://docs.astral.sh/uv/)).

## Licence

MIT
