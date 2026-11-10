#!/usr/bin/env python3
"""Summarize Ansible JSON callback output; exit 1 on failed/unreachable results."""
import argparse
import json
import sys


def summarize(data):
    if not isinstance(data, dict) or not isinstance(data.get("stats"), dict) or not data["stats"]:
        raise ValueError("expected a completed Ansible JSON report with nonempty stats")
    problems = []
    for play in data.get("plays", []):
        for task in play.get("tasks", []):
            name = task.get("task", {}).get("name", "<unnamed>")
            for host, result in task.get("hosts", {}).items():
                for state in ("failed", "unreachable"):
                    if result.get(state):
                        problems.append(f"{state}: {host}: {name}")
    # Recap catches failures absent from task records, including unreachable hosts.
    for host, stats in data["stats"].items():
        for state, key in (("failed", "failures"), ("unreachable", "unreachable")):
            count = stats.get(key, 0)
            if not isinstance(count, int) or isinstance(count, bool) or count < 0:
                raise ValueError(f"invalid {key} count for {host}")
            if count:
                problems.append(f"recap: {host}: {state}={count}")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", nargs="?", help="JSON report file (default: stdin)")
    args = parser.parse_args()
    try:
        if args.report:
            with open(args.report, encoding="utf-8") as stream:
                data = json.load(stream)
        else:
            data = json.load(sys.stdin)
        problems = summarize(data)
    except (OSError, ValueError, TypeError, AttributeError) as exc:
        print(f"Invalid Ansible report: {exc}", file=sys.stderr)
        return 2
    print("\n".join(problems) if problems else "No failed or unreachable tasks.")
    return int(bool(problems))


if __name__ == "__main__":
    sys.exit(main())
