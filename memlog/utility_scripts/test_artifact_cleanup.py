"""Unattended checks for artifact_cleanup.py; synthetic trees live under repository build/."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import time
import unittest

SPEC = importlib.util.spec_from_file_location("cleanup", Path(__file__).with_name("artifact_cleanup.py"))
CLEANUP = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CLEANUP)
DAY = 86400


def defaults(**overrides):
    values = dict(keep_runs=2, keep_candidates=1, result_days=7, temp_days=2, trace_days=14,
                  cache_budget_gb=20, review_mb=0, owner=None)
    values.update(overrides)
    return argparse.Namespace(**values)


class ArtifactCleanupTests(unittest.TestCase):
    def setUp(self):
        scratch = CLEANUP.ROOT / "build"
        scratch.mkdir(exist_ok=True)
        self.temp = tempfile.TemporaryDirectory(dir=scratch)
        self.root = Path(self.temp.name)
        self.now = time.time()

    def tearDown(self):
        self.temp.cleanup()

    def make(self, relative, age_days=0, files=("big.bin",)):
        path = self.root / relative
        path.mkdir(parents=True, exist_ok=True)
        for name in files:
            (path / name).write_bytes(b"x" * 2048)
        stamp = self.now - age_days * DAY
        for child in [path, *path.iterdir()]:
            os.utime(child, (stamp, stamp))
        return path

    def actions(self, args, corpus=""):
        return {e["path"]: e["action"] for e in CLEANUP.plan(self.root, args, self.now, corpus, set())}

    def test_newest_runs_are_kept_and_old_runs_slimmed(self):
        for index, age in enumerate((1, 3, 10, 20)):
            self.make(f"build/FocusedValidation/run-{index}", age)
        result = self.actions(defaults())
        self.assertEqual(result["build/FocusedValidation/run-0"], "keep")
        self.assertEqual(result["build/FocusedValidation/run-1"], "keep")
        self.assertEqual(result["build/FocusedValidation/run-2"], "slim")
        self.assertEqual(result["build/FocusedValidation/run-3"], "slim")

    def test_linked_evidence_is_kept(self):
        self.make("build/FocusedValidation/run-a", 1)
        self.make("build/FocusedValidation/run-b", 2)
        self.make("build/FocusedValidation/run-old7", 30)
        result = self.actions(defaults(), corpus="see build/FocusedValidation/run-old7/receipt.json")
        self.assertEqual(result["build/FocusedValidation/run-old7"], "keep")

    def test_caches_are_reused_until_over_budget(self):
        self.make("build/DevelopmentDerivedData", 30)
        self.assertEqual(self.actions(defaults())["build/DevelopmentDerivedData"], "keep")
        self.assertEqual(self.actions(defaults(cache_budget_gb=0))["build/DevelopmentDerivedData"], "delete")

    def test_candidates_keep_newest_whole_and_earlier_dmg_only(self):
        self.make("build/InstallerCandidate-1", 30, ("a.dmg",))
        self.make("build/InstallerCandidate-2", 20, ("a.dmg",))
        self.make("build/InstallerCandidate-3", 10, ("a.dmg",))
        self.make("build/release-failed", 12, ("failed.log",))
        self.make("build/release-new-failure", 1, ("failed.log",))
        result = self.actions(defaults(keep_candidates=2))
        self.assertEqual(result["build/InstallerCandidate-3"], "keep")
        self.assertEqual(result["build/InstallerCandidate-2"], "slim-dmg")
        self.assertEqual(result["build/InstallerCandidate-1"], "slim")
        self.assertEqual(result["build/release-failed"], "slim")
        self.assertEqual(result["build/release-new-failure"], "keep")

    def test_candidate_order_follows_the_dmg_not_the_folder(self):
        older = self.make("build/InstallerCandidate-old", 20, ("a.dmg",))
        self.make("build/InstallerCandidate-new", 5, ("a.dmg",))
        os.utime(older, (self.now, self.now))  # slimming touched the older folder
        result = self.actions(defaults(keep_candidates=2))
        self.assertEqual(result["build/InstallerCandidate-new"], "keep")
        self.assertEqual(result["build/InstallerCandidate-old"], "slim-dmg")

    def test_slim_dmg_keeps_the_installer(self):
        path = self.make("build/InstallerCandidate-9", 30, ("a.dmg", "release.log"))
        (path / "App.xcarchive").mkdir()
        CLEANUP.slim(path, keep_dmg=True)
        self.assertEqual(sorted(p.name for p in path.iterdir()), ["a.dmg", "release.log"])

    def test_owner_removes_own_temporary_data_at_once(self):
        path = self.make("build/my-task", 0)
        (path / CLEANUP.MARKER).write_text(json.dumps({"owner": "s1", "keep": False}))
        self.assertEqual(self.actions(defaults())["build/my-task"], "keep")
        self.assertEqual(self.actions(defaults(owner="s1"))["build/my-task"], "delete")
        self.assertEqual(self.actions(defaults(owner="s2"))["build/my-task"], "keep")

    def test_registered_worktree_is_only_reported(self):
        path = self.make("build/release-wt", 30)
        items = CLEANUP.plan(self.root, defaults(), self.now, "", {path.resolve()})
        self.assertEqual({e["path"]: e["action"] for e in items}["build/release-wt"], "review")

    def test_unknown_large_folders_are_review_only(self):
        self.make("build/Mystery", 90)
        self.make("DerivedData", 90)
        result = self.actions(defaults())
        self.assertEqual(result["build/Mystery"], "review")
        self.assertEqual(result["DerivedData"], "review")

    def test_slim_keeps_small_text_receipts(self):
        path = self.make("build/FocusedValidation/run-z", 30, ("receipt.json", "tests.log"))
        (path / "tests.xcresult").mkdir()
        CLEANUP.slim(path)
        self.assertEqual(sorted(p.name for p in path.iterdir()), ["receipt.json", "tests.log"])

    def test_apply_refuses_symlinks_and_paths_outside_build(self):
        outside = self.make("keepme", 30)
        link = self.root / "build" / "link-wt"
        link.parent.mkdir(exist_ok=True)
        link.symlink_to(outside)
        receipt = CLEANUP.apply(self.root, [{"path": "build/link-wt", "action": "delete"},
                                            {"path": "keepme", "action": "delete"}])
        self.assertTrue(all(r["result"].startswith("skipped") for r in receipt))
        self.assertTrue(outside.exists())


if __name__ == "__main__":
    unittest.main()
