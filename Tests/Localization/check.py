"""Check localization parity and argument contracts before bundling."""
import collections
import json
import pathlib
import plistlib
import re
import subprocess

resources = pathlib.Path("Resources")
with (resources / "Info.plist").open("rb") as source:
    info = plistlib.load(source)
languages = info["CFBundleLocalizations"]
assert info["CFBundleDevelopmentRegion"] == "en"
assert {"en", "zh-Hans"} <= set(languages)
assert {p.stem for p in resources.glob("*.lproj")} == set(languages)
slot = re.compile(r"%(?:\d+\$)?[-+0-9.]*[a-zA-Z@%]")


def read(lang, name):
    path = resources / (lang + ".lproj") / (name + ".strings")
    keys = re.findall(r'^"([^"]+)"\s*=', path.read_text(encoding="utf-8"), re.M)
    table = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))
    assert len(keys) == len(table), f"Check duplicate keys in {path}"
    return table


for filename in ["Localizable", "InfoPlist"]:
    english = read("en", filename)
    assert not any(re.search(r"[\u3400-\u9fff]", v) for v in english.values())
    for language in languages:
        other = read(language, filename)
        assert other.keys() == english.keys(), (language, other.keys() ^ english.keys())
        for key, value in other.items():
            assert value.strip(), (language, key)
            tokens = slot.findall(value)
            assert "%" not in slot.sub("", value), (language, key)
            if any("$" in token for token in tokens):
                assert collections.Counter(tokens) == collections.Counter(slot.findall(english[key])), (language, key)
            else:
                assert tokens == slot.findall(english[key]), (language, key)
    if filename == "Localizable":
        calls = set()
        for path in pathlib.Path("Sources").rglob("*.swift"):
            calls.update(re.findall(r'\bL\("([^"]+)"', path.read_text(encoding="utf-8")))
        assert calls == english.keys(), calls ^ english.keys()
        print(f"Verified {len(calls)} keys in {len(languages)} languages.")
    else:
        for key in ["CFBundleName", "CFBundleDisplayName", "NSLocalNetworkUsageDescription",
                    "NSNetworkVolumesUsageDescription", "NSRemovableVolumesUsageDescription"]:
            assert english[key] == info[key], key
