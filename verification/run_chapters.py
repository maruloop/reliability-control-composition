import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BOOK = ROOT / "books" / "reliability-control-composition"
sys.path.insert(0, str(ROOT))

from verification.z3_model import Composition


PYTHON_FENCE = re.compile(r"(?ms)^```python[ \t]*\r?\n(.*?)^```[ \t]*$")


def chapter_path(number: int) -> Path:
    matches = sorted(BOOK.glob(f"{number:02d}-*-analysis.md"))
    if len(matches) != 1:
        raise RuntimeError(f"expected one analysis page for chapter {number:02d}, found {len(matches)}")
    return matches[0]


def extract_code(path: Path) -> str:
    blocks = PYTHON_FENCE.findall(path.read_text(encoding="utf-8"))
    if len(blocks) != 1:
        raise RuntimeError(f"{path.relative_to(ROOT)} must contain exactly one canonical Python block; found {len(blocks)}")
    return blocks[0]


def run_chapter(number: int, session: Composition) -> Composition:
    path = chapter_path(number)
    code = extract_code(path)
    namespace = {
        "__name__": f"chapter_{number:02d}",
        "__file__": str(path),
        "__package__": "verification",
        "session": session,
    }
    print(f"\n=== Chapter {number:02d}: {path.stem} ===")
    exec(compile(code, f"{path.relative_to(ROOT)}:python", "exec"), namespace)
    updated = namespace.get("session")
    if not isinstance(updated, Composition):
        raise RuntimeError(f"{path.relative_to(ROOT)} must leave an updated Composition in session")
    return updated


def main() -> None:
    parser = argparse.ArgumentParser(description="Run executable Z3Py examples from chapter analysis pages.")
    parser.add_argument("--chapter", type=int, choices=range(1, 26), help="run one chapter, from 1 to 25")
    args = parser.parse_args()
    chapters = range(1, args.chapter + 1) if args.chapter is not None else range(1, 26)
    session = Composition()
    for number in chapters:
        session = run_chapter(number, session)
    print(f"\nPASS: built cumulative model through chapter {max(chapters):02d}")


if __name__ == "__main__":
    main()
