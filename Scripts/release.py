"""Build and verify macOS release assets without publishing anything."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

import public_source

ROOT = public_source.ROOT
VERSION = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"


def default_output():
    # The GitHub Actions uploader expects dist/release/. Keep local archives
    # out of desktop searches without changing the published artifact layout.
    name = "release" if os.environ.get("GITHUB_ACTIONS") == "true" else "release.noindex"
    return ROOT / "dist" / name


def release_version(tag, base):
    if not re.fullmatch(VERSION, base):
        raise ValueError("Invalid version in Resources/Info.plist")
    if tag is None:
        return base
    if not re.fullmatch("v" + VERSION, tag):
        raise ValueError("Expected a stable tag like v2.2.0")
    version = tag[1:]
    if tuple(map(int, version.split("."))) < tuple(map(int, base.split("."))):
        raise ValueError("Release tag predates the source version")
    return version


def release_notes(changelog, version, minimum, app_zip):
    # Include only this version. Avoid commit authors, email addresses and old release entries.
    heading = re.search(rf"^## {re.escape(version)}(?: — (.+))?$", changelog, re.M)
    title = f"PhonoCove {version}"
    body = ""
    if heading:
        if heading[1]:
            title += " — " + heading[1]
        body = re.split(r"^## ", changelog[heading.end():], maxsplit=1, flags=re.M)[0].strip()
    notes = f"""**{app_zip}** · macOS {minimum}+ · Apple silicon & Intel

Quit the player. If you have `Tingyu.app` or `听屿.app`, move it out of Applications first. Unzip the archive and drag `PhonoCove.app` to Applications. Your library and settings stay in place. The app is ad hoc signed and has not been notarized by Apple.

请先退出播放器。如有 `Tingyu.app` 或 `听屿.app`，请先将旧版移出「应用程序」。解压后将 `PhonoCove.app` 拖入「应用程序」。曲库和设置会保留。应用使用本地临时签名，未经 Apple 公证。

{body}

The matching PhonoCove and FFmpeg sources are attached. Check your downloads with SHA256SUMS.txt.

附件包含留声湾与 FFmpeg 对应源码，可用 SHA256SUMS.txt 校验下载文件。
"""
    return title, notes


def ffmpeg_source(notice, downloads):
    name = re.search(r"^FFmpeg ([0-9.]+)$", notice, re.M)
    checksum = re.search(r"^SHA-256\s+([0-9a-f]{64})$", notice, re.M)
    if not name or not checksum:
        raise ValueError("Missing FFmpeg source details in ThirdParty/NOTICE.txt")
    source = downloads / f"ffmpeg-{name[1]}.tar.xz"
    if hashlib.sha256(source.read_bytes()).hexdigest() != checksum[1]:
        raise ValueError("FFmpeg source does not match the bundled notice")
    return source


def verify_app(app, version, source_info):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if info != dict(source_info, CFBundleShortVersionString=version):
        raise ValueError("Packaged Info.plist does not match the release")
    if app.name != "PhonoCove.app" or info["CFBundleDisplayName"] != app.stem or info["CFBundleExecutable"] != "phonocove":
        raise ValueError("App filename and default display name must match")
    for lang in info["CFBundleLocalizations"]:
        resources = contents / "Resources" / (lang + ".lproj")
        for table in ("Localizable.strings", "InfoPlist.strings"):
            subprocess.run(["plutil", "-lint", resources / table], check=True)
        names = plistlib.loads((resources / "InfoPlist.strings").read_bytes())
        title = plistlib.loads((resources / "Localizable.strings").read_bytes())["app.name"]
        if names["CFBundleName"] != title or names["CFBundleDisplayName"] != title:
            raise ValueError(f"App and menu names differ in {lang}")
    for exe in ("MacOS/phonocove", "Helpers/ffmpeg", "Helpers/ffprobe"):
        path = contents / exe
        arches = subprocess.check_output(["lipo", "-archs", path], text=True).split()
        if set(arches) != {"arm64", "x86_64"}:
            raise ValueError(f"Missing architecture in {exe}")
        if os.fsencode(Path.home()) + b"/" in path.read_bytes():
            raise ValueError(f"Local home path in {exe}")


def package(tag, output):
    info = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
    version = release_version(tag, info["CFBundleShortVersionString"])
    entries = public_source.reviewed_files(ROOT)
    public_source.check_index(ROOT, entries)
    if output.exists():
        raise FileExistsError("Choose a fresh release output directory")
    output.parent.mkdir(parents=True, exist_ok=True)
    # Both the build and the verification unzip must stay out of Spotlight.
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".phonocove-", suffix=".noindex") as scratch:
        work = Path(scratch).resolve()
        env = dict(os.environ, PHONOCOVE_RELEASE_VERSION=version, BUILD_DIR=str(work / "build"),
                   COPYFILE_DISABLE="1")
        subprocess.run(["./build.sh", "release"], cwd=ROOT, env=env, check=True)
        app = work / "build/.release.noindex/PhonoCove.app"
        files = work / "release"
        files.mkdir()
        binary = files / f"phonocove-{version}-macOS-universal.zip"
        subprocess.run(["ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", app, binary],
                       env=env, check=True)
        subprocess.run(["ditto", "-x", "-k", binary, work / "check"], env=env, check=True)
        verify_app(work / "check" / app.name, version, info)

        source = files / f"phonocove-{version}-source.zip"
        public_source.archive(source, entries)
        notice = (ROOT / "ThirdParty/NOTICE.txt").read_text(encoding="utf-8")
        ffmpeg = ffmpeg_source(notice, ROOT / ".build/downloads")
        shutil.copyfile(ffmpeg, files / ffmpeg.name)
        sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
                       for path in (binary, source, files / ffmpeg.name))
        (files / "SHA256SUMS.txt").write_text(sums, encoding="ascii")
        title, notes = release_notes(entries["CHANGELOG.md"][0].decode(), version,
                                     info["LSMinimumSystemVersion"], binary.name)
        (files / "title.txt").write_text(title + "\n", encoding="utf-8")
        (files / "notes.md").write_text(notes, encoding="utf-8")
        files.rename(output)
    print(f"Verified PhonoCove {version} for arm64 and x86_64")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", nargs="?", help="Stable release tag. Omit to check the source version.")
    parser.add_argument("--output", type=Path, default=default_output())
    options = parser.parse_args()
    try:
        package(options.tag, options.output)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
