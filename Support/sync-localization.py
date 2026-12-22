#!/usr/bin/env python3
"""Validate SwiftUI catalogues and rebuild explicit in-app language resources."""
import argparse
import json
import re
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--add", type=Path, help="UTF-8 TSV of RU key, EN value, UK value")
parser.add_argument("--check", action="store_true", help="fail if JSON is stale")
args = parser.parse_args()
base = Path(__file__).resolve().parent.parent / "Resources"
languages = ("ru", "en", "uk")
catalog = {}
pattern = re.compile(r'("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");')
for language in languages:
    path = base / (language + ".lproj") / "Localizable.strings"
    entries = {}
    for index, line in enumerate(path.read_text("utf-8").splitlines(), 1):
        if not line.strip() or line.startswith("//"):
            continue
        match = pattern.fullmatch(line)
        if not match:
            raise ValueError(f"{path}:{index}: Invalid localization syntax")
        key, value = map(json.loads, match.groups())
        if key in entries:
            raise ValueError(f"{path}:{index}: Duplicate localization key")
        entries[key] = value
    catalog[language] = entries

if args.add:
    for line in args.add.read_text("utf-8").splitlines():
        if not line.strip():
            continue
        ru, en, uk = line.split("\t")
        for language, value in zip(languages, (ru, en, uk)):
            catalog[language].setdefault(ru, value)
    for language, entries in catalog.items():
        path = base / (language + ".lproj") / "Localizable.strings"
        path.write_text("// Interface translations. Technical names and user data remain unchanged.\n" +
                        "".join(f"{json.dumps(k, ensure_ascii=False)} = {json.dumps(v, ensure_ascii=False)};\n"
                                for k, v in sorted(entries.items())), "utf-8")

for language in languages:
    assert catalog[language].keys() == catalog["ru"].keys(), f"{language}: catalogue keys mismatch"
    for key, value in catalog[language].items():
        if not value:
            raise ValueError(f"{language}: empty value for {key}")

payload = json.dumps(catalog, ensure_ascii=False, sort_keys=True, indent=2) + "\n"
path = base / "AppLocalization.json"
if args.check:
    assert path.read_text("utf-8") == payload, "Explicit localization resource is stale"
else:
    path.write_text(payload, "utf-8")
print(f"Validated {len(catalog['ru'])} keys in all three languages")
