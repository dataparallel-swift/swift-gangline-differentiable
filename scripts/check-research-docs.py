#!/usr/bin/env python3
"""Check portable research Markdown without the excluded evidence artifacts."""

from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parent.parent
EXCLUDED_FILES = {ROOT / "INITIAL.md"}
def markdown_files():
    if (ROOT / ".git").exists():
        tracked = subprocess.check_output(
            ["git", "-C", str(ROOT), "ls-files", "-z", "--", "*.md"]
        ).decode().split("\0")
        return sorted(
            ROOT / name for name in tracked if name and
            ("/" not in name or name.startswith("docs/"))
        )
    return sorted(ROOT.glob("*.md")) + sorted((ROOT / "docs").rglob("*.md"))


FILES = [path for path in markdown_files() if path not in EXCLUDED_FILES]
CHECKED_FILES = set(FILES)
ERRORS = []
LINKS = 0


def headings(text):
    """GitHub-style slugs for the simple headings used by these documents."""
    slugs = set()
    counts = {}
    in_fence = False
    for line in text.splitlines():
        if line.startswith("```"):
            in_fence = not in_fence
        if in_fence or not re.match(r"^#{1,6} ", line):
            continue
        title = re.sub(r"^#{1,6} +", "", line).lower()
        slug = re.sub(r"[^\w\- ]", "", title).replace(" ", "-")
        number = counts.get(slug, 0)
        counts[slug] = number + 1
        slugs.add(slug if number == 0 else f"{slug}-{number}")
    return slugs


for path in FILES:
    name = path.relative_to(ROOT)
    text = path.read_text()
    if not text.endswith("\n"):
        ERRORS.append(f"{name}: missing final newline")
    fence = None
    for number, line in enumerate(text.splitlines(), 1):
        if line.rstrip() != line:
            ERRORS.append(f"{name}:{number}: trailing whitespace")
        if re.match(r"^(<<<<<<< |=======|>>>>>>> )", line):
            ERRORS.append(f"{name}:{number}: conflict marker")
        if line.startswith("```"):
            fence = None if fence is not None else line[3:].strip()
        elif fence == "text" and (not line.isascii() or len(line) > 72):
            ERRORS.append(f"{name}:{number}: diagram must be ASCII and <=72 columns")
    if fence is not None:
        ERRORS.append(f"{name}: unclosed code fence")
    # Repository documents use inline Markdown links without nested parentheses.
    for raw in re.findall(r"\]\(([^)]+)\)", text):
        target = urlsplit(raw.strip("<>"))
        if target.scheme or target.netloc:
            continue
        LINKS += 1
        resolved = (path.parent / unquote(target.path)).resolve() if target.path else path
        if not resolved.is_relative_to(ROOT):
            ERRORS.append(f"{name}: link escapes repository: {raw}")
            continue
        relative = resolved.relative_to(ROOT)
        if resolved in EXCLUDED_FILES:
            ERRORS.append(f"{name}: link needs excluded brief: {raw}")
        elif relative.parts and relative.parts[0] == "experiments":
            ERRORS.append(f"{name}: link needs excluded experiments: {raw}")
        elif relative.parts[:2] == ("docs", "reference") and resolved.suffix == ".pdf":
            ERRORS.append(f"{name}: link needs excluded PDF: {raw}")
        elif not resolved.exists() or (resolved.suffix == ".md" and resolved not in CHECKED_FILES):
            ERRORS.append(f"{name}: missing target: {raw}")
        elif target.fragment and resolved.suffix == ".md":
            if unquote(target.fragment) not in headings(resolved.read_text()):
                ERRORS.append(f"{name}: missing heading: {raw}")

if ERRORS:
    print("\n".join(ERRORS), file=sys.stderr)
    sys.exit(1)
print(f"Research documentation checks passed: {len(FILES)} Markdown files, {LINKS} local links.")
