#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ALLOWED = ROOT / "Scripts/allowed-comments.txt"
HASH_SUFFIXES = {".sh", ".py", ".yml", ".yaml"}

STRING_START = re.compile(r'(#*)("""(?=\n)|")')
EXTENDED_REGEX = re.compile(r"(#+)/(?:\\.|[^\\])*?/\1", re.DOTALL)
BARE_REGEX = re.compile(r"/(?![\s/*])(?:\\.|[^\\/\n])+/")
BEFORE_REGEX = re.compile(r"(?:^|[(=,:\[{!&|?;~]|\b(?:return|in|try|case))[ \t]*$")
BLOCK_MARK = re.compile(r"/\*|\*/")


def block_comment_end(text, start):
    depth = 0
    for mark in BLOCK_MARK.finditer(text, start):
        depth += 1 if mark[0] == "/*" else -1
        if depth == 0:
            return mark.end()
    return len(text)


def regex_literal(text, i):
    if text[i] == "#":
        return EXTENDED_REGEX.match(text, i)
    line_start = text.rfind("\n", 0, i) + 1
    return BARE_REGEX.match(text, i) if BEFORE_REGEX.search(text[line_start:i]) else None


def swift_comments(text):
    strings = []
    depths = [0]
    in_string = False
    i = 0
    while i < len(text):
        if in_string:
            hashes, quote = strings[-1]
            escape = "\\" + hashes
            if text.startswith(escape + "(", i):
                depths.append(0)
                in_string = False
                i += len(escape) + 1
            elif text.startswith(escape, i):
                i += len(escape) + 1
            elif text.startswith(quote + hashes, i):
                strings.pop()
                in_string = False
                i += len(quote + hashes)
            else:
                i += 1
            continue

        if text.startswith(("//", "/*"), i):
            if text[i + 1] == "/":
                end = text.find("\n", i)
                end = len(text) if end < 0 else end
            else:
                end = block_comment_end(text, i)
            first = text.count("\n", 0, i) + 1
            for offset, line in enumerate(text[i:end].split("\n")):
                if line.strip():
                    yield first + offset, line.strip()
            i = end
        elif text[i] in '#"' and (start := STRING_START.match(text, i)):
            strings.append(start.groups())
            in_string = True
            i = start.end()
        elif text[i] in "#/" and (literal := regex_literal(text, i)):
            i = literal.end()
        else:
            if text[i] == "(":
                depths[-1] += 1
            elif text[i] == ")":
                if depths[-1] == 0 and len(depths) > 1:
                    depths.pop()
                    in_string = True
                else:
                    depths[-1] -= 1
            i += 1


def hash_comments(text):
    for number, line in enumerate(text.split("\n"), 1):
        line = line.strip()
        if line.startswith("#") and not (number == 1 and line.startswith("#!")):
            yield number, line


def comments(path):
    if path.suffix == ".swift":
        return swift_comments(path.read_text(encoding="utf-8"))
    if path.suffix in HASH_SUFFIXES:
        return hash_comments(path.read_text(encoding="utf-8"))
    return ()


def main():
    listed = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT, check=True, capture_output=True, text=True,
    ).stdout
    allowed = set(ALLOWED.read_text(encoding="utf-8").splitlines())
    found = [
        f"{name}:{number}: {comment}"
        for name in sorted(set(filter(None, listed.split("\0"))))
        if (ROOT / name).is_file()
        for number, comment in comments(ROOT / name)
        if f"{name}: {comment}" not in allowed
    ]
    if not found:
        return 0
    print("\n".join(found))
    print(
        f"\n{len(found)} comment lines are not allowed. Delete them and commit before you"
        "\npush. Make the code say it with a better name instead. Only if a reader would"
        "\nbreak the code without the comment, add it to Scripts/allowed-comments.txt as"
        "\n`path: comment`, one entry per line, and give the reason in the pull request."
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
