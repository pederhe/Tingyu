"""Create a small synthetic, offline music library with mixed artist credits."""
import json
import pathlib
import sqlite3
import sys

base = pathlib.Path(sys.argv[1])
base.mkdir(parents=True, exist_ok=False)
root = str(base / "Offline")
(base / "sources.json").write_text(json.dumps(dict(roots=[root], hidden=[])))
credits = ["谭咏麟", "譚詠麟", "Alan Tam", "王菲 & Alan Tam", "王菲", "Faye Wong"]
with sqlite3.connect(base / "tracks.sqlite") as db:
    db.execute("CREATE TABLE files(path TEXT PRIMARY KEY, stamp TEXT, rows BLOB NOT NULL)")
    for i, artist in enumerate(credits):
        folder = f"{root}/Album {i}"
        path = f"{folder}/Music{'.dsf' if i == 2 else '.flac'}"
        item = dict(path=path, title=f"曲目 {i}", artist=artist, album=f"唱片 {i}",
                    format="DSD64" if i == 2 else "FLAC", rate=2822400 if i == 2 else 96000,
                    bits=1 if i == 2 else 24, duration=180, start=0, number=1, added=1234,
                    id=path, albumID=folder, albumArtist=artist, disc=1, year=2000+i)
        db.execute("INSERT INTO files VALUES(?,?,?)", (path, "fixture", json.dumps([item]).encode()))
