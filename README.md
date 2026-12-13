# videoferry

Moves videos out of Apple Photos onto a drive, month by month. Frees iCloud space without losing a file.

## What it does

1. Shows a table: month, number of videos, size, how many sit only in iCloud.
2. You pick months: `2024`, `2024-03`, `2024-01..2024-06`, several with commas, or `all`.
3. A folder picker opens on the list of drives. Pick the drive or a folder on it.
4. Copies each video to `<folder>/YYYY/YYYY-MM/YYYY-MM-DD_HHMMSS_<name>`. iCloud-only videos are downloaded on the way. Edited videos also get their edited version.
5. **Verifier:** reads every file back from the drive and compares its SHA-256 fingerprint with the bytes that came out of Photos.
6. Deletes only the videos that passed the verifier, after you say yes. macOS asks once more. Deleted videos stay in Recently Deleted for 30 days.

A run that stops can be started again with the same months. Files already on the drive are skipped. Files that failed the verifier are copied again.

Every run writes `videoferry-manifest-<time>.csv` into the folder: one row per video with path, fingerprint and result.

## Use

```
videoferry                    # full run
videoferry --list             # table only
videoferry --keep             # copy and verify, never delete
videoferry --months 2024 --dest /Volumes/Drive
videoferry --shared           # only the iCloud Shared Library
videoferry verify <manifest>  # check an earlier run's files again
videoferry delete <manifest>  # verify again, then delete that run's videos
```

## Setup on a new Mac

1. Install uv: `curl -LsSf https://astral.sh/uv/install.sh | sh`
2. Get the script: clone this repo, or copy `videoferry.py` over.
3. `chmod +x videoferry.py && ln -s "$PWD/videoferry.py" ~/.local/bin/videoferry`
4. First run: macOS asks "Terminal would like to access your Photos". Allow it.
   If reading the library still fails, give Terminal Full Disk Access in
   System Settings > Privacy & Security.

The first run takes about 30 seconds: uv fetches osxphotos and PyObjC once.

## Limits

- Videos only. Photos stay.
- Hidden videos are skipped while the Hidden album is locked. Unhide them to include them.
- FAT32 drives can't hold files over 4 GB. The script stops if a picked video is bigger. Use exFAT or APFS.
- Space frees up only after Recently Deleted is emptied, or after 30 days.
