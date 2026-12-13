#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "osxphotos>=0.76",
#   "pyobjc-framework-Photos",
#   "pyobjc-framework-Cocoa",
# ]
# ///
"""videoferry: move videos out of Apple Photos onto a drive, month by month.

  videoferry                  month table, pick months, pick folder, copy, verify, delete
  videoferry --list           only show the month table
  videoferry --months 2024-01..2024-06,2025 --dest /Volumes/Drive
  videoferry --keep           copy and verify, never delete
  videoferry --shared         only videos in the iCloud Shared Library
  videoferry --personal       only videos in the personal library
  videoferry verify <manifest.csv>   re-check an earlier run's files on the drive
  videoferry delete <manifest.csv>   verify again, then delete that run's videos

Files land in <folder>/YYYY/YYYY-MM/YYYY-MM-DD_HHMMSS_<original name>.

Every file gets a SHA-256 fingerprint while it is read from Photos. After all
copies are done, the verifier reads every file back from the drive (bypassing
the cache) and compares fingerprints. Only videos that pass are deleted.
Deleting goes through PhotoKit: macOS asks once, then the videos sit in
Recently Deleted for 30 days.
"""

import argparse
import csv
import datetime as dt
import fcntl
import hashlib
import logging
import os
import plistlib
import re
import shutil
import subprocess
import sys
import threading
import time
from collections import defaultdict
from pathlib import Path

import Foundation
import osxphotos
import Photos

logging.getLogger("osxphotos").setLevel(logging.ERROR)

STATE = Path.home() / ".local/state/videoferry"
FAT_LIMIT = 4 * 1024**3 - 1
CHUNK = 8 * 1024 * 1024
F_NOCACHE = 48
F_FULLFSYNC = 51
FIELDS = ["uuid", "date", "month", "file", "sha256", "edited_file", "edited_sha256",
          "bytes", "copied", "verified", "note"]


# ---------- helpers ----------

def human(n: int) -> str:
    if n >= 1e9:
        return f"{n / 1e9:.1f} GB"
    if n >= 1e6:
        return f"{n / 1e6:.0f} MB"
    return f"{n / 1e3:.0f} KB"


def month_of(p) -> str:
    return p.date.strftime("%Y-%m")


def target_name(p) -> str:
    name = Path(p.original_filename or p.filename)
    return f"{p.date.strftime('%Y-%m-%d_%H%M%S')}_{name.stem}{name.suffix}"


def edited_name(p) -> str:
    ext = Path(p.path_edited).suffix if p.path_edited else ".mov"
    return f"{Path(target_name(p)).stem}_edited{ext}"


def ask(prompt: str) -> str:
    try:
        return input(prompt).strip()
    except EOFError:
        return ""


def no_cache(fd: int):
    try:
        fcntl.fcntl(fd, F_NOCACHE, 1)
    except OSError:
        pass


def full_sync(fh):
    fh.flush()
    try:
        fcntl.fcntl(fh.fileno(), F_FULLFSYNC)
    except OSError:
        os.fsync(fh.fileno())


def drive_hash(path: Path) -> str:
    """SHA-256 of a file read back from the disk, not from the cache."""
    h = hashlib.sha256()
    fd = os.open(path, os.O_RDONLY)
    try:
        no_cache(fd)
        while chunk := os.read(fd, CHUNK):
            h.update(chunk)
    finally:
        os.close(fd)
    return h.hexdigest()


def write_manifest(path: Path, rows):
    with path.open("w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(rows)


# ---------- library ----------

def load_videos(scope: str):
    print("Reading Photos library ...", flush=True)
    db = osxphotos.PhotosDB(verbose=None)
    vids = db.photos(movies=True, images=False)
    vids = [p for p in vids if not (getattr(p, "syndicated", False) and not getattr(p, "saved_to_library", True))]
    in_shared_albums = sum(1 for p in vids if p.shared)
    vids = [p for p in vids if not p.shared]  # shared iCloud albums: free no storage, deleting hits every member
    hidden = sum(1 for p in vids if p.hidden)
    vids = [p for p in vids if not p.hidden]  # locked Hidden album: PhotoKit can neither read nor delete them
    shared = sum(1 for p in vids if p.shared_library)
    if scope == "shared":
        vids = [p for p in vids if p.shared_library]
    elif scope == "personal":
        vids = [p for p in vids if not p.shared_library]
    return db, vids, shared, hidden, in_shared_albums


def table(vids):
    by = defaultdict(lambda: [0, 0, 0])
    for p in vids:
        row = by[month_of(p)]
        row[0] += 1
        row[1] += p.original_filesize or 0
        row[2] += 1 if p.ismissing else 0
    return dict(sorted(by.items()))


def print_table(by):
    print(f"\n{'Month':<9}{'Videos':>8}{'Size':>11}{'iCloud only':>13}")
    year, ytot = None, [0, 0, 0]

    def flush_year():
        if year:
            print(f"{year + ' all':<9}{ytot[0]:>8}{human(ytot[1]):>11}{ytot[2]:>13}\n")

    for m, (n, b, miss) in by.items():
        if m[:4] != year:
            flush_year()
            year, ytot = m[:4], [0, 0, 0]
        print(f"{m:<9}{n:>8}{human(b):>11}{miss:>13}")
        ytot = [ytot[0] + n, ytot[1] + b, ytot[2] + miss]
    flush_year()
    tot = [sum(v[i] for v in by.values()) for i in range(3)]
    print(f"{'Total':<9}{tot[0]:>8}{human(tot[1]):>11}{tot[2]:>13}\n")


def parse_months(spec: str, available) -> list:
    avail = list(available)
    if spec.strip().lower() == "all":
        return avail
    picked = set()
    for tok in re.split(r"[,\s]+", spec.strip()):
        if not tok:
            continue
        if ".." in tok:
            a, b = tok.split("..", 1)
            a = a if len(a) == 7 else a + "-01"
            b = b if len(b) == 7 else b + "-12"
            picked |= {m for m in avail if a <= m <= b}
        elif re.fullmatch(r"\d{4}", tok):
            picked |= {m for m in avail if m.startswith(tok)}
        elif re.fullmatch(r"\d{4}-\d{2}", tok):
            if tok in avail:
                picked.add(tok)
            else:
                print(f"  no videos in {tok}, skipped")
        else:
            raise ValueError(f"cannot read '{tok}'. Use 2024, 2024-03, 2024-01..2024-06 or all")
    return sorted(picked)


# ---------- destination ----------

def choose_folder() -> Path | None:
    """Open the macOS folder picker, starting at the list of drives."""
    script = ('POSIX path of (choose folder with prompt "Where should the videos go? '
              'Pick your drive or a folder on it." default location (POSIX file "/Volumes"))')
    r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    if r.returncode == 0 and r.stdout.strip():
        return Path(r.stdout.strip())
    if "User canceled" in r.stderr or "-128" in r.stderr:
        return None
    typed = ask("Folder picker unavailable. Type the folder path: ")
    return Path(typed).expanduser() if typed else None


def fs_type(path: Path) -> str:
    try:
        out = subprocess.run(["diskutil", "info", "-plist", str(path)], capture_output=True).stdout
        return plistlib.loads(out).get("FilesystemType", "")
    except Exception:
        return ""


# ---------- copy ----------

def pk_asset(uuid):
    res = Photos.PHAsset.fetchAssetsWithLocalIdentifiers_options_([f"{uuid}/L0/001"], None)
    return res.firstObject() if res.count() else None


def pk_stream(uuid, part: Path, edited: bool):
    """Stream the original (or edited) video from Photos/iCloud into part.
    Returns (sha256, error)."""
    asset = pk_asset(uuid)
    if asset is None:
        return None, "not found by PhotoKit"
    want = Photos.PHAssetResourceTypeFullSizeVideo if edited else Photos.PHAssetResourceTypeVideo
    res = [r for r in Photos.PHAssetResource.assetResourcesForAsset_(asset) if r.type() == want]
    if not res:
        return None, "no such file in Photos"
    opts = Photos.PHAssetResourceRequestOptions.alloc().init()
    opts.setNetworkAccessAllowed_(True)
    mgr = Photos.PHAssetResourceManager.defaultManager()
    h = hashlib.sha256()
    done, box = threading.Event(), {"err": None}
    fo = part.open("wb")
    no_cache(fo.fileno())
    rid = None

    def on_data(data):
        if box["err"]:
            return
        try:
            b = bytes(data)
            h.update(b)
            fo.write(b)
        except Exception as e:  # e.g. drive full or unplugged
            box["err"] = str(e)
            if rid is not None:
                mgr.cancelDataRequest_(rid)

    def on_done(err):
        if err and not box["err"]:
            box["err"] = err.localizedDescription()
        done.set()

    rid = mgr.requestDataForAssetResource_options_dataReceivedHandler_completionHandler_(
        res[0], opts, on_data, on_done)
    start = time.time()
    while not done.is_set():
        Foundation.NSRunLoop.currentRunLoop().runUntilDate_(Foundation.NSDate.dateWithTimeIntervalSinceNow_(0.2))
        if time.time() - start > 1800:
            mgr.cancelDataRequest_(rid)
            box["err"] = box["err"] or "download timed out"
            break
    try:
        full_sync(fo)
    finally:
        fo.close()
    return (None, box["err"]) if box["err"] else (h.hexdigest(), None)


def local_copy(src: str, part: Path) -> str:
    h = hashlib.sha256()
    with open(src, "rb") as fi, part.open("wb") as fo:
        no_cache(fo.fileno())
        while chunk := fi.read(CHUNK):
            h.update(chunk)
            fo.write(chunk)
        full_sync(fo)
    return h.hexdigest()


def fetch_file(p, out: Path, edited: bool):
    """Copy or download one file to out. Returns (sha256 of the source bytes, error)."""
    part = out.with_name(out.name + ".part")
    part.unlink(missing_ok=True)
    local = p.path_edited if edited else p.path
    try:
        if local and Path(local).exists():
            sha, err = local_copy(local, part), None
        else:
            sha, err = pk_stream(p.uuid, part, edited)
        if err:
            part.unlink(missing_ok=True)
            return None, err
        part.replace(out)
        ts = p.date.timestamp()
        os.utime(out, (ts, ts))
        return sha, None
    except OSError as e:
        part.unlink(missing_ok=True)
        return None, str(e)


def known_hashes(dest: Path) -> dict:
    """Source fingerprints from earlier runs into this folder, keyed by file path.
    Files whose latest verification failed are marked None, so they get copied again."""
    known = {}
    for m in sorted(dest.glob("videoferry-manifest-*.csv")):
        try:
            for r in csv.DictReader(m.open()):
                failed = r.get("verified") == "no"
                for kf, ks in (("file", "sha256"), ("edited_file", "edited_sha256")):
                    if r.get(kf):
                        known[r[kf]] = None if failed else (r.get(ks) or known.get(r[kf]))
        except Exception:
            pass
    return known


def source_hash_for_existing(p, f: Path, edited: bool, known: dict) -> str | None:
    """Fingerprint of the source for a file already on the drive (resume)."""
    if str(f) in known and known[str(f)] is None:
        return None  # failed verification last time: copy again
    local = p.path_edited if edited else p.path
    if local and Path(local).exists():
        h = hashlib.sha256()
        with open(local, "rb") as fi:
            while chunk := fi.read(CHUNK):
                h.update(chunk)
        return h.hexdigest()
    return known.get(str(f))


def copy_one(p, dest: Path, known: dict) -> dict:
    folder = dest / p.date.strftime("%Y") / month_of(p)
    folder.mkdir(parents=True, exist_ok=True)
    expect = p.original_filesize or 0
    orig = folder / target_name(p)
    row = {"uuid": p.uuid, "date": p.date.isoformat(), "month": month_of(p), "file": str(orig),
           "sha256": "", "edited_file": "", "edited_sha256": "", "bytes": expect,
           "copied": "no", "verified": "", "note": ""}

    def size_ok(f: Path) -> bool:
        return f.exists() and f.stat().st_size > 0 and (expect == 0 or f.stat().st_size == expect)

    sha = source_hash_for_existing(p, orig, False, known) if size_ok(orig) else None
    if sha:
        row["note"] = "already there"
    else:
        row["note"] = "downloaded" if p.ismissing else "copied"
        sha, err = fetch_file(p, orig, edited=False)
        if err:
            row["note"] = f"error: {err}"
            return row
    if not size_ok(orig):
        size = orig.stat().st_size if orig.exists() else 0
        row["note"] = f"size mismatch: {human(size)} on drive vs {human(expect)} in Photos"
        return row
    row["sha256"] = sha

    if p.hasadjustments:
        ed = folder / edited_name(p)
        row["edited_file"] = str(ed)
        esha = source_hash_for_existing(p, ed, True, known) if ed.exists() and ed.stat().st_size > 0 else None
        if not esha:
            esha, err = fetch_file(p, ed, edited=True)
            if err:
                row["note"] = f"edited version failed: {err}"
                return row
        row["edited_sha256"] = esha
        row["note"] += " + edited"
    row["copied"] = "yes"
    return row


# ---------- verify ----------

def verify_rows(rows) -> tuple[int, list]:
    """Read every copied file back from the drive and compare fingerprints. Sets row['verified']."""
    todo = [r for r in rows if r["copied"] == "yes"]
    total = sum(int(r["bytes"] or 0) for r in todo)
    print(f"\nVerifier: reading {len(todo)} videos ({human(total)}) back from the drive ...", flush=True)
    passed, failed = 0, []
    for i, r in enumerate(todo, 1):
        problems = []
        for key_file, key_sha in (("file", "sha256"), ("edited_file", "edited_sha256")):
            f = r[key_file]
            if not f:
                continue
            fp = Path(f)
            if not fp.exists():
                problems.append(f"{fp.name} missing on drive")
            elif not r[key_sha]:
                problems.append(f"{fp.name} has no source fingerprint")
            elif drive_hash(fp) != r[key_sha]:
                problems.append(f"{fp.name} differs from the source")
        if not problems:
            f = Path(r["file"])
            if int(r["bytes"] or 0) not in (0, f.stat().st_size):
                problems.append(f"{f.name} has the wrong size")
        ok = not problems
        r["verified"] = "yes" if ok else "no"
        if ok:
            passed += 1
        else:
            failed.append((Path(r["file"]).name, "; ".join(problems)))
        if i % 25 == 0 or i == len(todo):
            print(f"  {i}/{len(todo)} checked", flush=True)
    for r in rows:
        if r["copied"] != "yes":
            r["verified"] = "no"
    return passed, failed


def report_verify(passed, failed, n_copied_fail):
    print(f"Verifier: {passed} videos match their source fingerprint byte for byte.")
    for name, why in failed:
        print(f"  FAILED {name}: {why}")
    if failed or n_copied_fail:
        print(f"  {len(failed) + n_copied_fail} videos did not pass. They stay in Photos.")


# ---------- delete ----------

def photokit_delete(uuids) -> int:
    if not uuids:
        return 0
    ids = [f"{u}/L0/001" for u in uuids]
    res = Photos.PHAsset.fetchAssetsWithLocalIdentifiers_options_(ids, None)
    assets = [res.objectAtIndex_(i) for i in range(res.count())]
    if len(assets) != len(uuids):
        print(f"  note: Photos found {len(assets)} of {len(uuids)} videos (others already gone)")
    if not assets:
        return 0
    print(f"  macOS now asks to confirm deleting {len(assets)} videos. Click Delete.")
    lib = Photos.PHPhotoLibrary.sharedPhotoLibrary()

    def change():
        Photos.PHAssetChangeRequest.deleteAssets_(assets)

    ok, err = lib.performChangesAndWait_error_(change, None)
    if not ok:
        print(f"  nothing deleted: {err.localizedDescription() if err else 'cancelled'}")
        return 0
    return len(assets)


def offer_delete(rows, manifest: Path):
    ok_rows = [r for r in rows if r["verified"] == "yes"]
    if not ok_rows:
        print("Nothing to delete.")
        return
    size = sum(int(r["bytes"] or 0) for r in ok_rows)
    if ask(f"\nDelete the {len(ok_rows)} verified videos ({human(size)}) from Photos? [y/N] ").lower() != "y":
        print(f'Nothing deleted. Later: videoferry delete "{manifest}"')
        return
    n = photokit_delete([r["uuid"] for r in ok_rows])
    if n:
        print(f"Deleted {n} videos. They sit in Recently Deleted for 30 days; "
              "empty it in Photos to free the space now.")


def load_manifest(path: Path):
    rows = list(csv.DictReader(path.open()))
    for r in rows:
        for k in FIELDS:
            r.setdefault(k, "")
    return rows


# ---------- main ----------

def main():
    if len(sys.argv) >= 2 and sys.argv[1] in ("verify", "delete"):
        if len(sys.argv) != 3:
            sys.exit(f"usage: videoferry {sys.argv[1]} <manifest.csv>")
        manifest = Path(sys.argv[2]).expanduser()
        rows = load_manifest(manifest)
        passed, failed = verify_rows(rows)
        write_manifest(manifest, rows)
        report_verify(passed, failed, sum(1 for r in rows if r["copied"] != "yes"))
        if sys.argv[1] == "delete":
            offer_delete(rows, manifest)
        return

    ap = argparse.ArgumentParser(prog="videoferry", description="Move Photos videos to a drive by month.")
    ap.add_argument("--list", action="store_true", help="only show the month table")
    ap.add_argument("--months", help="e.g. 2024, 2024-03, 2024-01..2024-06, all")
    ap.add_argument("--dest", help="target folder; without it the folder picker opens")
    ap.add_argument("--keep", action="store_true", help="copy and verify only, never delete")
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--shared", action="store_true", help="only the iCloud Shared Library")
    g.add_argument("--personal", action="store_true", help="only the personal library")
    a = ap.parse_args()
    scope = "shared" if a.shared else "personal" if a.personal else "all"

    db, vids, shared, hidden, in_albums = load_videos(scope)
    print(f"Library: {db.library_path}")
    print(f"Videos in scope '{scope}': {len(vids)}  (in Shared Library: {shared})")
    if in_albums:
        print(f"Skipped {in_albums} videos in shared iCloud albums: they use no iCloud storage, and deleting them removes them for everyone in the album.")
    if hidden:
        print(f"Skipped {hidden} hidden videos: the locked Hidden album blocks access. Unhide them to include them.")
    if not vids:
        return
    by = table(vids)
    print_table(by)
    if a.list:
        return

    spec = a.months or ask("Which months? (2024, 2024-03, 2024-01..2024-06, several with commas, all): ")
    if not spec:
        print("No months picked.")
        return
    months = parse_months(spec, by.keys())
    sel = sorted((p for p in vids if month_of(p) in months), key=lambda p: p.date)
    if not sel:
        print("No videos in those months.")
        return
    need = sum(p.original_filesize or 0 for p in sel)
    miss = sum(1 for p in sel if p.ismissing)
    print(f"\nPicked {len(months)} months: {len(sel)} videos, {human(need)}, {miss} to download from iCloud.")

    if a.dest:
        dest = Path(a.dest).expanduser()
    else:
        print("Opening the folder picker ...")
        dest = choose_folder()
    if not dest:
        print("No folder picked.")
        return
    if not dest.is_dir():
        sys.exit(f"Not a folder: {dest}")
    free = shutil.disk_usage(dest).free
    extra = sum(p.original_filesize or 0 for p in sel if p.hasadjustments)
    print(f"Folder: {dest}  ({human(free)} free)")
    if free < (need + extra) * 1.05:
        sys.exit(f"Not enough space: need about {human(int((need + extra) * 1.05))}.")
    if fs_type(dest) in ("msdos", "fat32"):
        big = [p for p in sel if (p.original_filesize or 0) > FAT_LIMIT]
        if big:
            sys.exit(f"Drive is FAT32 and {len(big)} videos are over 4 GB. Use an exFAT or APFS drive.")
    if ask(f"Copy {len(sel)} videos to {dest}? [Y/n] ").lower() == "n":
        print("Stopped.")
        return

    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    manifest = dest / f"videoferry-manifest-{stamp}.csv"
    known = known_hashes(dest)
    rows = []
    with manifest.open("w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=FIELDS)
        w.writeheader()
        for i, p in enumerate(sel, 1):
            print(f"[{i:>4}/{len(sel)}] {target_name(p)}  {human(p.original_filesize or 0)} ...", end=" ", flush=True)
            row = copy_one(p, dest, known)
            print(("ok, " if row["copied"] == "yes" else "FAILED, ") + row["note"], flush=True)
            w.writerow(row)
            fh.flush()
            rows.append(row)

    n_copy_fail = sum(1 for r in rows if r["copied"] != "yes")
    print(f"\nCopied: {len(rows) - n_copy_fail}. Failed to copy: {n_copy_fail} (stay in Photos).")
    passed, failed = verify_rows(rows)
    write_manifest(manifest, rows)
    STATE.mkdir(parents=True, exist_ok=True)
    shutil.copy2(manifest, STATE / manifest.name)
    report_verify(passed, failed, n_copy_fail)
    print(f"Manifest: {manifest}")

    if a.keep:
        print(f'Nothing deleted (--keep). Later: videoferry delete "{manifest}"')
        return
    offer_delete(rows, manifest)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped. Run the same months again to resume; finished files are skipped.")
