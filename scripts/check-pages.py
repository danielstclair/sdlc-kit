from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit


class Page(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.ids = set()
        self.links = []
        self.skill_tables = []
        self.feed(source)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.ids.add(attrs["id"])
        if "href" in attrs:
            self.links.append(attrs["href"])
        if tag == "table" and "data-skill" in attrs:
            self.skill_tables.append(attrs["data-skill"])


def main():
    root = Path(__file__).resolve().parents[1] / "docs"
    pages = {path: Page(path.read_text(encoding="utf-8")) for path in root.rglob("*.html")}
    errors = []
    destinations = {path: set() for path in pages}

    for path, page in pages.items():
        for href in page.links:
            link = urlsplit(href)
            if link.scheme or link.netloc:
                continue
            target = (path.parent / unquote(link.path)).resolve() if link.path else path
            if target.is_dir():
                target /= "index.html"
            if not target.is_relative_to(root) or not target.is_file():
                errors.append(f"{path.relative_to(root)}: unpublished target {href!r}")
                continue
            destinations[path].add(target)
            if target in pages and link.fragment and unquote(link.fragment) not in pages[target].ids:
                errors.append(f"{path.relative_to(root)}: missing anchor {href!r}")

    landing, guide = root / "index.html", root / "guide" / "index.html"
    for source, target in [(landing, guide), (guide, landing)]:
        if target not in destinations.get(source, set()):
            errors.append(f"{source.relative_to(root)} must link to {target.relative_to(root)}")

    skills = {path.parent.name for path in (root.parent / "skills").glob("*/SKILL.md")}
    tables = [skill for page in pages.values() for skill in page.skill_tables]
    for skill in sorted(skills | set(tables)):
        if skill not in skills:
            errors.append(f"Interface table for unknown skill: {skill}")
        elif tables.count(skill) != 1:
            errors.append(f"Expected one interface table for {skill}, found {tables.count(skill)}")

    if errors:
        raise SystemExit("\n".join(errors))
    print(f"Checked local links and anchors across {len(pages)} Pages HTML files.")


if __name__ == "__main__":
    main()
