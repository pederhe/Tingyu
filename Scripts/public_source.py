#!/usr/bin/env python3
"""Validate and optionally export a reviewed source tree, without its Git history."""
import argparse
import hashlib
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = "Scripts/public-files.txt"

# Do not print matches. Logs can be public even when local validation fails.
RULES = {
    "local path": r"(?<![\w.])/(?:Users|home|var/folders|private/var/folders)/[^\s/]+",
    "email": r"[\w.+-]+@(?:[a-z0-9-]+\.)+[a-z]{2,}",
    "private IPv4": r"(?<![\d.])(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d{1,3}){2}(?![\d.])",
    "network share": r"""\bsmb://(?!storage\.example/|服务器|192\.0\.2\.5:1445/|studio\.local:445/|(?:user@)?host[/:"])[\w.\[-]+""",
    "volume path": r"""/Volumes/(?!(?:music|BenchmarkMusic|Mock|Archive(?:-1)?)(?=[/'"(\s]))[\w.-]+""",
    "URL credentials": r"(?://)[^/\s:@]+:[^/\s@]+@",
    "private key": r"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "access token": r"\b(?:gh[pousr]_[A-Za-z0-9]{25,}|github_pat_\w{30,}|(?:AKIA|ASIA)[A-Z0-9]{16}|sk-[\w-]{24,}|xox[baprs]-[\w-]{20,})",
    "credential": r"""(?:password|api[_-]?key|access[_-]?token|client[_-]?secret)\s*["']?\s*[:=]\s*["'][^"'\s]{6,}["']""",
    "device identifier": r"(?:AppleUSBAudioEngine:[\w.-]+|(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b)",
}
PATTERNS = {label: re.compile(rule, re.I) for label, rule in RULES.items()}


def check_text(name, data):
    if b"\0" in data:
        raise ValueError(f"{name}: unexpected binary content")
    try:
        contents = data.decode("utf-8")
    except UnicodeDecodeError:
        raise ValueError(f"{name}: expected UTF-8 text") from None
    for label, pattern in PATTERNS.items():
        hit = pattern.search(contents)
        if hit:
            line = contents.count("\n", 0, hit.start()) + 1
            raise ValueError(f"{name}:{line}: possible {label}")


def regular_file(root, name):
    path = PurePosixPath(name)
    if (not path.parts or str(path) != name or path.is_absolute() or "\\" in name
            or any(p.lower() in {"..", ".git", ".build", "build", "dist", ".ds_store", ".env",
                                 ".ssh", "secrets", ".netrc"}
                   or p.lower().startswith(("._", ".env.")) for p in path.parts)):
        raise ValueError("Unsafe path in public manifest")
    file = root
    for part in path.parts:
        file = file / part
        if file.is_symlink():
            raise ValueError(f"{name}: symbolic links are not allowed")
    if not file.is_file():
        raise ValueError(f"{name}: missing or not a regular file")
    return file


def reviewed_files(root):
    entries = {}
    listing = regular_file(root, MANIFEST).read_bytes()
    check_text(MANIFEST, listing)
    for line in listing.decode().splitlines():
        if not line or line.startswith("#"):
            continue
        kind, name = line.split(" ", 1)
        if name in entries:
            raise ValueError(f"{name}: duplicate entry")
        file = regular_file(root, name)
        data = file.read_bytes()
        if kind in ("text", "exec"):
            check_text(name, data)
        elif hashlib.sha256(data).hexdigest() != kind:
            raise ValueError(f"{name}: asset differs from the reviewed SHA-256")
        if bool(file.stat().st_mode & stat.S_IXUSR) != (kind == "exec"):
            raise ValueError(f"{name}: executable permission mismatch")
        entries[name] = (data, 0o755 if kind == "exec" else 0o644)
    if MANIFEST not in entries or entries[MANIFEST][0] != listing:
        raise ValueError("The manifest must include itself and remain unchanged")
    return entries


def check_index(root, entries):
    records = subprocess.check_output(["git", "ls-files", "--stage", "-z"], cwd=root)
    index = {}
    for record in records.decode().split("\0")[:-1]:
        header, path = record.split("\t", 1)
        mode, oid, stage = header.split()
        if stage != "0":
            raise ValueError("Resolve Git conflicts before exporting.")
        index[path] = (mode, oid)
    if set(index) != set(entries):
        raise ValueError("Git index differs from the public manifest. Review git status locally.")
    # Check the bytes that would actually be committed, even for skip-worktree files.
    for name, (data, mode) in entries.items():
        git_mode, oid = index[name]
        digest = hashlib.new("sha256" if len(oid) == 64 else "sha1")
        digest.update(f"blob {len(data)}\0".encode())
        digest.update(data)
        if git_mode != f"100{mode:o}" or digest.hexdigest() != oid:
            raise ValueError(f"{name}: staged mode or content differs from the reviewed file.")


def archive(path, entries):
    # Write the inspected bytes, never a directory walk, xattrs, local timestamps or commit IDs.
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "x") as target:
        for name, (data, mode) in sorted(entries.items()):
            info = ZipInfo("phonocove/" + name)
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | mode) << 16
            target.writestr(info, data, compress_type=ZIP_DEFLATED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tracked", action="store_true", help="also require the Git index to match")
    parser.add_argument("--zip", type=Path, help="create a new source ZIP without overwriting existing files")
    args = parser.parse_args()
    entries = reviewed_files(ROOT)
    if args.tracked:
        check_index(ROOT, entries)
    if args.zip:
        archive(args.zip, entries)
    print(f"Checked {len(entries)} public files.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
