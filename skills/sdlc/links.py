#!/usr/bin/env python3
import re
import sys
from pathlib import Path

LINK = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)\)")
FENCE = re.compile(r"^\s*(```|~~~)")


def slug(heading):
    text = re.sub(r"[`*]|\[([^\]]*)\]\([^)]*\)", r"\1", heading.strip().lower())
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


def prose_lines(path):
    fenced = False
    for line in path.read_text(errors="replace").splitlines():
        if FENCE.match(line):
            fenced = not fenced
            continue
        if not fenced:
            yield line


def anchors(path):
    seen = {}
    found = set()
    for line in prose_lines(path):
        match = re.match(r"^#{1,6}\s+(.*)$", line)
        if not match:
            continue
        base = slug(match.group(1))
        count = seen.get(base, 0)
        seen[base] = count + 1
        found.add(base if count == 0 else f"{base}-{count}")
    return found


def links(path):
    for line in prose_lines(path):
        line = re.sub(r"`[^`]*`", "", line)
        for target in LINK.findall(line):
            if not re.match(r"^(https?:|mailto:|<)", target):
                yield target


def broken(root, path):
    try:
        targets = list(links(path))
    except OSError as error:
        yield f"{path.relative_to(root)}: unreadable ({error.strerror})"
        return
    for target in targets:
        file_part, _, anchor = target.partition("#")
        destination = path if not file_part else (path.parent / file_part).resolve()
        if not destination.exists():
            yield f"{path.relative_to(root)}: {target} (no such file)"
        elif anchor and destination.suffix == ".md" and anchor not in anchors(destination):
            yield f"{path.relative_to(root)}: {target} (no such heading)"


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    files = [
        root / "README.md",
        root / "CONTRIBUTING.md",
        root / "CHANGELOG.md",
        *sorted((root / "docs").glob("*.md")),
        *sorted((root / "skills").rglob("*.md")),
        *sorted((root / "agents").rglob("*.md")),
    ]
    problems = [problem for file in files if file.exists() for problem in broken(root, file)]
    print("\n".join(problems))
    return 1 if problems else 0


sys.exit(main())
