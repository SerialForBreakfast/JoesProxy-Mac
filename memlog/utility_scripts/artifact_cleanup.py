"""Report, and on request remove, stale build and test artifacts. Dependency-free.

Default is a report. `--apply` removes only what the rules below mark `delete`, and only while
the serial build lane is idle. Nothing tracked by Git, linked from a document, or outside the
listed roots is ever removed. Items marked `review` need the maintainer.

Rules (ages use the newest modification time of the item and its direct children):
- cache      build/DevelopmentDerivedData, build/SourcePackages. Kept and reused. Reset only
             when larger than --cache-budget-gb.
- run        build/FocusedValidation/run-*. The newest --keep-runs and linked runs are kept.
             Older than --result-days: bulky contents are removed; small text receipts stay.
- result     *.xcresult, HostTestResults/*, release-test-results/*. Removed after --result-days.
- candidate  Installer, release, export and archive builds. The newest with a DMG is kept whole;
             the next --keep-candidates minus one keep only their DMG and text receipts. A failed
             attempt older than that newest DMG is slimmed at once; others after --result-days.
- temp       Folders whose owner marker says temporary, or named *-wt / *-worktree / *scratch*.
             Removed after --temp-days, or at once with --owner matching their marker.
- trace      memlog/Instruments-Results/*.trace bundles. Removed after --trace-days.
- review     Anything else large. Reported only.

Owner markers: `artifact_cleanup.py claim PATH --owner ID --purpose TEXT [--keep]` writes
`.artifact-owner.json` so the report can say who made a folder and whether it is temporary.
"""
import argparse
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MARKER = ".artifact-owner.json"
CACHES = ("DevelopmentDerivedData", "SourcePackages")
CANDIDATE = re.compile(r"^(InstallerCandidate|ReleaseCandidate|PrivateCandidate|PublicPreview|release-|free-.*-test|developer-id-export|dmg-staging)|\.xcarchive$", re.I)
TEMP = re.compile(r"(-wt|-worktree|scratch)$", re.I)
TEXT_EVIDENCE = (".log", ".json", ".txt", ".md", ".sha256", ".patch")
SMALL = 1 << 20
REFERENCE_DIRS = ("docs", "memlog", ".agents")
REFERENCE_FILES = ("README.md", "RELEASE.md", "CHANGELOG.md", "Tasks.md", "AGENTS.md")
BUSY = ("xcodebuild", "xctest", "swift-frontend")


def size_of(path):
    if path.is_symlink() or path.is_file():
        return path.lstat().st_size
    total = 0
    for base, dirs, files in os.walk(path):
        for name in files:
            try:
                total += os.lstat(os.path.join(base, name)).st_size
            except OSError:
                pass
    return total


def age_days(path, now):
    newest = path.lstat().st_mtime
    if path.is_dir() and not path.is_symlink():
        for child in path.iterdir():
            try:
                newest = max(newest, child.lstat().st_mtime)
            except OSError:
                pass
    return (now - newest) / 86400


def owner_of(path):
    try:
        return json.loads((path / MARKER).read_text())
    except (OSError, ValueError):
        return None


def reference_corpus(root):
    chunks = []
    paths = [root / name for name in REFERENCE_FILES]
    for name in REFERENCE_DIRS:
        base = root / name
        if base.is_dir():
            for path in base.rglob("*"):
                if "Instruments-Results" in path.parts and path.suffix != ".md":
                    continue
                paths.append(path)
    for path in paths:
        try:
            if path.is_file() and not path.is_symlink() and path.suffix in (".md", ".json", ".txt") and path.stat().st_size <= 2 * SMALL:
                chunks.append(path.read_text(errors="ignore"))
        except OSError:
            pass
    return "\n".join(chunks)


def is_referenced(root, path, corpus):
    relative = str(path.relative_to(root))
    if relative in corpus:
        return True
    name = path.name
    return len(name) >= 8 and bool(re.search(r"\d", name)) and name in corpus


def git_tracked(root, path):
    result = subprocess.run(["git", "-C", str(root), "ls-files", "--error-unmatch", "--", str(path.relative_to(root))],
                            capture_output=True)
    return result.returncode == 0


def registered_worktrees(root):
    result = subprocess.run(["git", "-C", str(root), "worktree", "list", "--porcelain"], capture_output=True, text=True)
    return {Path(line[9:]).resolve() for line in result.stdout.splitlines() if line.startswith("worktree ")}


def item(path, kind, action, reason, root, now):
    return {"path": str(path.relative_to(root)), "kind": kind, "action": action, "reason": reason,
            "bytes": size_of(path), "ageDays": round(age_days(path, now), 1), "owner": (owner_of(path) or {}).get("owner")}


def plan(root, args, now=None, corpus=None, worktrees=None):
    now = now or time.time()
    corpus = reference_corpus(root) if corpus is None else corpus
    worktrees = registered_worktrees(root) if worktrees is None else worktrees
    build = root / "build"
    items = []
    if not build.is_dir():
        return items

    def keep_or(path, kind, stale, action, reason):
        if path.is_symlink():
            return item(path, kind, "keep", "symbolic link; never followed", root, now)
        if path.resolve() in worktrees:
            return item(path, kind, "review", "registered Git worktree; remove with git worktree remove", root, now)
        if is_referenced(root, path, corpus):
            return item(path, kind, "keep", "linked from a document", root, now)
        if stale:
            return item(path, kind, action, reason, root, now)
        return item(path, kind, "keep", "recent", root, now)

    for name in CACHES:
        path = build / name
        if path.is_dir():
            over = size_of(path) > args.cache_budget_gb * (1 << 30)
            items.append(item(path, "cache", "delete" if over else "keep",
                              f"over {args.cache_budget_gb} GB budget; rebuilt on next build" if over else "shared cache; reused", root, now))

    runs_dir = build / "FocusedValidation"
    if runs_dir.is_dir():
        runs = sorted((p for p in runs_dir.iterdir() if p.is_dir() and p.name.startswith("run-")),
                      key=lambda p: p.lstat().st_mtime, reverse=True)
        for index, path in enumerate(runs):
            if index < args.keep_runs:
                items.append(item(path, "run", "keep", f"among newest {args.keep_runs}", root, now))
            else:
                items.append(keep_or(path, "run", age_days(path, now) > args.result_days, "slim",
                                     f"older than {args.result_days} days; keep text receipts only"))
        for path in runs_dir.iterdir():
            if path.suffix == ".xcresult":
                items.append(keep_or(path, "result", age_days(path, now) > args.result_days, "delete",
                                     f"result bundle older than {args.result_days} days"))

    candidates = []
    for path in sorted(build.iterdir()):
        if path.name in CACHES or path.name == "FocusedValidation" or path.name.startswith("."):
            continue
        marker = owner_of(path) if path.is_dir() else None
        if marker and not marker.get("keep", False) and args.owner and marker.get("owner") == args.owner:
            items.append(item(path, "temp", "delete", "your temporary data; task finished", root, now))
        elif (marker and not marker.get("keep", False)) or (path.is_dir() and TEMP.search(path.name)):
            items.append(keep_or(path, "temp", age_days(path, now) > args.temp_days, "delete",
                                 f"temporary; older than {args.temp_days} days"))
        elif path.suffix == ".xcresult":
            items.append(keep_or(path, "result", age_days(path, now) > args.result_days, "delete",
                                 f"result bundle older than {args.result_days} days"))
        elif path.name in ("HostTestResults", "release-test-results") and path.is_dir():
            for child in sorted(path.iterdir()):
                items.append(keep_or(child, "result", age_days(child, now) > args.result_days, "delete",
                                     f"older than {args.result_days} days"))
        elif (path.is_dir() or path.suffix == ".dmg") and CANDIDATE.search(path.name):
            candidates.append(path)
        elif path.is_dir() and size_of(path) >= args.review_mb * SMALL:
            items.append(item(path, "review", "review", "unrecognized; maintainer decides", root, now))

    # Order by the installer's own date: slimming a folder changes the folder's date, not the DMG's.
    def dmg_time(path):
        return max((d.lstat().st_mtime for d in path.glob("*.dmg")), default=None) if path.is_dir() else path.lstat().st_mtime
    shipped = sorted((p for p in candidates if (p.suffix == ".dmg" or any(p.glob("*.dmg")))), key=dmg_time, reverse=True)
    newest_time = dmg_time(shipped[0]) if shipped else None
    for path in candidates:
        if shipped and path == shipped[0]:
            items.append(item(path, "candidate", "keep", "newest build with a DMG", root, now))
        elif path in shipped[1:args.keep_candidates]:
            items.append(keep_or(path, "candidate", True, "slim-dmg", "earlier DMG; keep the DMG and text receipts"))
        elif path not in shipped and newest_time and path.lstat().st_mtime < newest_time:
            items.append(keep_or(path, "candidate", True, "slim", "failed attempt superseded by a newer DMG; keep text receipts"))
        else:
            items.append(keep_or(path, "candidate", age_days(path, now) > args.result_days, "slim",
                                 "superseded; keep text receipts only"))

    traces = root / "memlog" / "Instruments-Results"
    if traces.is_dir():
        for path in sorted(traces.rglob("*.trace")):
            if path.is_dir():
                items.append(keep_or(path, "trace", age_days(path, now) > args.trace_days, "delete",
                                     f"trace older than {args.trace_days} days"))

    for name in ("DerivedData", ".build", ".audit_scratch"):
        path = root / name
        if path.is_dir() and not path.is_symlink():
            items.append(item(path, "review", "review", "outside build/; maintainer decides", root, now))
    return items


def lane_is_idle(root):
    for name in BUSY:
        if subprocess.run(["pgrep", "-x", name], capture_output=True).returncode == 0:
            return None, f"{name} is running"
    lock_path = root / "build" / "FocusedValidation" / "serial.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    if lock_path.is_symlink():
        return None, "serial lock is a symbolic link"
    handle = open(lock_path, "a")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        handle.close()
        return None, "the serial build lane is held"
    return handle, None


def safe_target(root, path):
    resolved = path.resolve()
    allowed = (root / "build", root / "memlog" / "Instruments-Results")
    return (not path.is_symlink() and any(resolved.is_relative_to(base) and resolved != base for base in allowed)
            and not git_tracked(root, path))


def remove(path):
    # Finder or Dropbox can drop a .DS_Store into a folder while it is being removed; retry briefly.
    for attempt in range(3):
        try:
            if path.is_dir() and not path.is_symlink():
                shutil.rmtree(path)
            elif path.exists() or path.is_symlink():
                path.unlink()
            return
        except OSError:
            if attempt == 2:
                raise
            time.sleep(0.5)


def slim(path, keep_dmg=False):
    removed = 0
    for child in list(path.iterdir()):
        if child.is_file() and not child.is_symlink() and child.suffix in TEXT_EVIDENCE and child.stat().st_size <= SMALL:
            continue
        if keep_dmg and child.is_file() and not child.is_symlink() and child.suffix == ".dmg":
            continue
        removed += size_of(child)
        remove(child)
    return removed


def apply(root, items):
    receipt = []
    for entry in items:
        if entry["action"] not in ("delete", "slim", "slim-dmg"):
            continue
        path = root / entry["path"]
        if not path.exists() or not safe_target(root, path):
            receipt.append({**entry, "result": "skipped: unsafe or missing"})
            continue
        try:
            if entry["action"] in ("slim", "slim-dmg") and path.is_dir():
                freed = slim(path, keep_dmg=entry["action"] == "slim-dmg")
            else:
                freed = size_of(path)
                remove(path)
        except OSError as error:
            receipt.append({**entry, "result": f"failed: {error.strerror}"})
            continue
        receipt.append({**entry, "result": "removed", "freedBytes": freed})
    return receipt


def human(count):
    for unit in ("B", "KB", "MB", "GB"):
        if count < 1024 or unit == "GB":
            return f"{count:.1f} {unit}" if unit != "B" else f"{count} B"
        count /= 1024


def claim(path, owner, purpose, keep):
    path = path.resolve()
    if not path.is_relative_to(ROOT / "build") or path == ROOT / "build":
        raise SystemExit("Claims are limited to folders inside build/")
    path.mkdir(parents=True, exist_ok=True)
    (path / MARKER).write_text(json.dumps({"owner": owner, "purpose": purpose, "keep": keep,
                                           "created": time.strftime("%Y-%m-%dT%H:%M:%S%z")}, indent=2))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command")
    claim_parser = sub.add_parser("claim", help="mark a build/ folder with its owner and purpose")
    claim_parser.add_argument("path")
    claim_parser.add_argument("--owner", required=True)
    claim_parser.add_argument("--purpose", required=True)
    claim_parser.add_argument("--keep", action="store_true", help="evidence to keep, not temporary")
    parser.add_argument("--apply", action="store_true", help="remove items marked delete or slim")
    parser.add_argument("--owner", help="also remove temporary folders claimed by this owner, regardless of age")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--keep-runs", type=int, default=5)
    parser.add_argument("--keep-candidates", type=int, default=2)
    parser.add_argument("--result-days", type=float, default=7)
    parser.add_argument("--temp-days", type=float, default=2)
    parser.add_argument("--trace-days", type=float, default=14)
    parser.add_argument("--cache-budget-gb", type=float, default=20)
    parser.add_argument("--review-mb", type=float, default=100)
    args = parser.parse_args(argv)
    if args.command == "claim":
        claim(Path(args.path), args.owner, args.purpose, args.keep)
        return 0

    lock = None
    if args.apply:
        lock, reason = lane_is_idle(ROOT)
        if lock is None:
            print(f"Not cleaning: {reason}. Nothing was removed.")
            return 75
    items = plan(ROOT, args)
    result = apply(ROOT, items) if args.apply else items
    if args.apply:
        out = ROOT / "build" / "CleanupReceipts"
        out.mkdir(exist_ok=True)
        (out / time.strftime("cleanup-%Y%m%d-%H%M%S.json")).write_text(json.dumps(result, indent=2))
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        for entry in sorted(result, key=lambda e: (e["action"], -e["bytes"])):
            print(f"{entry['action']:7} {human(entry['bytes']):>9}  {entry['ageDays']:>6}d  {entry['kind']:9} {entry['path']}  — {entry.get('result', entry['reason'])}")
        reclaim = sum(e["bytes"] for e in items if e["action"] in ("delete", "slim", "slim-dmg"))
        review = sum(e["bytes"] for e in items if e["action"] == "review")
        verb = "Freed about" if args.apply else "Would free up to"
        print(f"\n{verb} {human(reclaim)}. {human(review)} needs your review.")
        if not args.apply:
            print("Report only. Run with --apply to remove items marked delete or slim.")
    if lock:
        lock.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
