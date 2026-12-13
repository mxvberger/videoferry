# videoferry

Videos fill up iCloud. videoferry moves them from Apple Photos to a drive you own, checks every copy, and only then removes them from Photos. The drive becomes a video library you can browse and watch like Photos, without iCloud.

A free, open-source Mac app. It runs only on your Mac.

![Choosing videos to move](docs/screenshot-browse.png)

## Why

Videos are the biggest files in a photo library. iCloud Photos keeps the whole library in iCloud: a video can't stay in Photos and out of iCloud. To free the space, the video has to leave the library. videoferry makes that safe.

## What it does

**1. Choose.** videoferry lists your videos by month and shows how much space each month takes. For each video you decide: keep it in Photos, move it to the drive, or delete it without a copy. Tick a whole month at once, or watch the videos one by one and press K, M or D. Suggestions point at short clips, possible duplicates and the biggest videos.

**2. Move.** Pick your drive. videoferry checks that everything fits and copies each video, downloading it from iCloud if needed. Then it reads every copy back from the drive and compares it with the original, bit for bit. Only videos that match can be removed from Photos. macOS asks you to confirm, and removed videos stay in Recently Deleted for 30 days.

**3. Watch again.** Switch to **Library** to browse the drive like Photos: by month, favourites, albums, person, or on a map. Search by month, album or name. Watch a video, share it, mark it a favourite, or put it back in Photos with its date, place and albums. With the drive unplugged the library still shows every video; plug the drive in to watch.

![The library on the drive](docs/screenshot-library.png)

## Built not to lose anything

- Nothing leaves Photos until its copy has been read back from the drive and matches the original.
- A file already on the drive is never overwritten.
- Favourites can't be deleted without a copy.
- Videos in shared iCloud albums are left alone. They don't use your storage, and removing them would remove them for everyone in the album.
- If a run stops halfway, the next run picks up where it left off.
- **Check drive** reads every video back and compares it with its fingerprint from the day it was copied. Drives can damage files without warning; this finds it while another copy still exists.
- **Mirror** copies the library to a second drive and checks every copy. Later runs copy only what's new. The sidebar shows when the mirror falls behind.

## The library on the drive

Plain folders and plain video files, playable on any computer. No database, no special format.

```
videoferry/2026/2026-08/2026-08-14_183012_IMG_4417.MOV        one person
videoferry/Sam/2026/2026-08/2026-08-14_183012_IMG_4417.MOV    several people, one folder each
```

The first move to a drive asks whose videos these are. A family can share one drive: each person gets a folder, and a video two people both have is stored once. A library for one person can take more people later.

Each run writes a log on the drive (`videoferry-manifest-*.csv`) with what Photos knew about every video: date, albums, favourite, place and fingerprint. Edited videos keep both versions. Thumbnails go in the hidden `.videoferry` folder.

## Install

1. Download `videoferry-<version>.zip` from [Releases](../../releases) and open it.
2. Drag `videoferry` into your Applications folder.
3. Open it. macOS says it can't check the app, because videoferry isn't registered with Apple. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to videoferry. Confirm with your password.

You do steps 3 and 4 once. After that videoferry opens like any app.

Needs macOS 14 Sonoma or newer. Runs on Apple silicon and Intel Macs.

## Privacy

videoferry has no account, no analytics and no server. It reads Photos through Apple's own interface (PhotoKit), so the Photos app can stay closed. The only network traffic is Photos downloading videos from iCloud, and Apple Maps loading the map in Library.

## For developers

```
swift build                     # debug build (use Xcode's toolchain: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer)
swift test                      # unit tests: log, resume, naming, verifier, space checks, library layout, mirror, drive check
./scripts/build-app.sh          # dist/videoferry.app + zip, universal, ad-hoc signed
.build/debug/Videoferry --snapshot <dir>                   # renders every screen with demo data to PNG
.build/debug/Videoferry --clicktest                        # clicks the main screens offscreen
.build/debug/Videoferry --playtest photos <png>            # opens a real video in the player offscreen
.build/debug/Videoferry --selftest <dir> [name]            # copies and verifies 3 real videos into a library, never deletes
.build/debug/Videoferry --librarytest <library> <mirror>   # reads a library, checks it, mirrors it, checks the mirror
```

Pushing a tag `v*` builds the app on GitHub Actions, tests it on an Intel Mac, and attaches the zip to a release.

## Open source

videoferry is open source under the MIT licence: anyone can use, change and share it. Bug reports and pull requests are welcome.
