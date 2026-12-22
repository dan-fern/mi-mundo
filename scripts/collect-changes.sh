#!/usr/bin/env bash
# Moves the changelog fragments in changes/ (see changes/README.md) into the
# Unreleased section of CHANGELOG.md, then deletes them. Each entry goes to
# the top of its `### ` heading, which is added if Unreleased lacks it.
set -euo pipefail

cd "$(dirname "$0")/.."
python3 -I - <<'PY'
import pathlib, re, sys

fragments = sorted(p for p in pathlib.Path("changes").glob("*.md") if p.name != "README.md")
if not fragments:
    sys.exit(print("No changelog fragments to collect."))

# Heading -> entries. Everything is checked before anything is written.
entries = {}
for path in fragments:
    parts = re.split(r"^(### .+?)[ \t]*\n", path.read_text().strip() + "\n", flags=re.M)
    if parts[0].strip() or len(parts) < 3 or not all(body.strip() for body in parts[2::2]):
        sys.exit(f"error: {path} must be '### ' headings, each followed by entries")
    for heading, body in zip(parts[1::2], parts[2::2]):
        entries.setdefault(heading, []).append(body.strip("\n") + "\n")

changelog = pathlib.Path("CHANGELOG.md")
match = re.search(r"^## \[Unreleased\]\n(.*?)(?=^## |\Z)", changelog.read_text(), flags=re.M | re.S)
if not match:
    sys.exit("error: no '## [Unreleased]' section in CHANGELOG.md")
text, section, new_headings = match.string, match.group(1), ""
for heading, bodies in entries.items():
    block = "".join(bodies)
    section, found = re.subn(rf"^{re.escape(heading)}\n", lambda m: m.group(0) + block,
                             section, count=1, flags=re.M)
    if not found:
        new_headings += f"{heading}\n{block}\n"
section = "\n" + new_headings + section.lstrip("\n")
changelog.write_text(text[:match.start(1)] + section + text[match.end(1):])

for path in fragments:
    path.unlink()
print(f"Collected {len(fragments)} fragment(s) into CHANGELOG.md.")
PY
