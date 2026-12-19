"""Exercise the export boundary on disposable, synthetic data."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Scripts"))
import public_source as export


class SourceExportTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.listing = self.root / export.MANIFEST
        self.listing.parent.mkdir()
        self.listing.write_text(f"text {export.MANIFEST}\ntext README.md\n")
        self.readme = self.root / "README.md"
        self.readme.write_text("留声湾\n")

    def test_unlisted_files_and_git_history_never_exported(self):
        (self.root / "Settings.json").write_text("{}")
        (self.root / ".git").mkdir()
        (self.root / ".git/config").write_text("private")
        files = export.reviewed_files(self.root)
        dest = self.root / "test.zip"
        export.archive(dest, files)
        with ZipFile(dest) as archive:
            self.assertEqual(set(archive.namelist()), {"phonocove/" + export.MANIFEST, "phonocove/README.md"})
            self.assertFalse(archive.comment)
            self.assertEqual(archive.read("phonocove/README.md"), self.readme.read_bytes())

    def test_export_keeps_script_mode_and_omits_local_metadata(self):
        script = self.root / "build.sh"
        script.write_text("#!/bin/sh\n")
        script.chmod(0o755)
        self.listing.write_text(self.listing.read_text() + "exec build.sh\n")
        files = export.reviewed_files(self.root)
        first = self.root / "one.zip"
        second = self.root / "two.zip"
        export.archive(first, files)
        export.archive(second, files)
        self.assertEqual(first.read_bytes(), second.read_bytes())
        with self.assertRaises(FileExistsError):
            export.archive(first, files)
        with ZipFile(first) as archive:
            self.assertEqual(archive.getinfo("phonocove/build.sh").external_attr >> 16 & 0o777, 0o755)
            for info in archive.infolist():
                self.assertFalse(info.extra or info.comment)
                self.assertEqual(info.date_time, (1980, 1, 1, 0, 0, 0))

    def test_sensitive_text_is_rejected_without_echoing_the_value(self):
        for text in ["/" + "Users/example/file", "person" + "@example.invalid",
                     "192." + "168.1.55", "ghp_" + "A" * 36, "smb://" + "name:pwd" + "@host/share",
                     "smb://" + "personal.local/share", "/Volumes/" + "Private", "10." + "20.30.40",
                     "-----BEGIN " + "PRIVATE KEY-----", "AppleUSBAudio" + "Engine:example"]:
            self.readme.write_text(text)
            with self.assertRaises(ValueError) as error:
                export.reviewed_files(self.root)
            self.assertNotIn(text, str(error.exception))

    def test_paths_and_changed_assets(self):
        for unsafe in ("../unrelated", "/tmp/outside", ".git/config", "build/screenshot.png",
                       ".env.local", ".ssh/config", "secrets/access"):
            with self.assertRaises(ValueError):
                export.regular_file(self.root, unsafe)
        self.readme.unlink()
        self.readme.symlink_to(self.listing)
        with self.assertRaises(ValueError):
            export.reviewed_files(self.root)
        self.readme.unlink()
        self.readme.write_bytes(b"\0not reviewed")
        with self.assertRaises(ValueError):
            export.reviewed_files(self.root)
        self.listing.write_text(f"text {export.MANIFEST}\n{'0' * 64} README.md\n")
        with self.assertRaises(ValueError):
            export.reviewed_files(self.root)

    def test_staged_mismatches_and_extras_fail(self):
        def git(*args):
            subprocess.run(["git", *args], cwd=self.root, check=True)
        git("init", "-q")
        git("add", "README.md", export.MANIFEST)
        files = export.reviewed_files(self.root)
        export.check_index(self.root, files)
        self.readme.write_text("Unstaged")
        with self.assertRaises(ValueError):
            export.check_index(self.root, export.reviewed_files(self.root))
        self.readme.write_bytes(files["README.md"][0])
        git("update-index", "--chmod=+x", "README.md")
        with self.assertRaises(ValueError):
            export.check_index(self.root, files)
        git("update-index", "--chmod=-x", "README.md")
        export.check_index(self.root, files)
        (self.root / "local.txt").write_text("extra")
        git("add", "local.txt")
        with self.assertRaises(ValueError):
            export.check_index(self.root, files)


if __name__ == "__main__":
    unittest.main()
