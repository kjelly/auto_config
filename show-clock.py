#!/usr/bin/env python3
"""Read Vim/Neovim --startuptime logs; show sourced scripts by descending self time."""
import argparse
import re
import sys

SOURCE = re.compile(r"^\s*\d+(?:\.\d+)?\s+(?:(?:\d+(?:\.\d+)?)\s+)?(\d+(?:\.\d+)?):\s+sourcing\s+(.+?)\s*$")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", nargs="?", help="log file (default: stdin)")
    args = parser.parse_args()
    try:
        if args.report:
            with open(args.report, encoding="utf-8") as stream:
                lines = stream.readlines()
        else:
            lines = sys.stdin.readlines()
    except (OSError, UnicodeError) as exc:
        print(f"Cannot read startup log: {exc}", file=sys.stderr)
        return 2
    entries = [(float(m[1]), m[2]) for line in lines if (m := SOURCE.match(line))]
    if not entries:
        print("No sourced-script timing records found.", file=sys.stderr)
        return 1
    for elapsed, name in sorted(entries, key=lambda item: item[0], reverse=True):
        print(f"{elapsed:.3f} ms  {name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
