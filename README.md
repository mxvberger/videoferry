# videoferry

Move videos from Apple Photos to a drive, month by month. Every copy is checked before anything leaves Photos.

![videoferry](docs/screenshot-browse.png)

## What it does

1. Shows your videos by month, with how much space each month takes. Sort by date or by size.
2. You tick the months to move, then leave out any single video with its circle, or tick single videos alone. Click any video to watch it.
3. You pick your drive. videoferry checks that everything fits.
4. It copies each video, downloading it from iCloud if needed, then reads every copy back from the drive and compares it with the original, bit for bit.
5. Only then can you remove the videos from Photos. macOS asks you to confirm. Removed videos stay in Recently Deleted for 30 days.

Videos land on the drive as `videoferry/2026/2026-08/2026-08-14_183012_IMG_4417.MOV`, sorted by year and month. Edited videos get their edited version too.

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
swift test                      # unit tests: log file, resume, naming, verifier, space checks
./scripts/build-app.sh          # dist/videoferry.app + zip, universal, ad-hoc signed
.build/debug/Videoferry --snapshot <dir>   # renders every screen with demo data to PNG
.build/debug/Videoferry --selftest <dir>   # copies and verifies 3 real videos, never deletes
.build/debug/Videoferry --playtest photos <png>   # opens a real video in the preview player offscreen
.build/debug/Videoferry --clicktest        # clicks the browse screen offscreen: circles, months, player
```

Pushing a tag `v*` builds the app on GitHub Actions and attaches the zip to a release.

`cli/videoferry.py` is the same engine as a command-line tool (uses [osxphotos](https://github.com/RhetTbull/osxphotos), run with [uv](https://docs.astral.sh/uv/)).

## Licence

MIT
