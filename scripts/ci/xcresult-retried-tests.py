#!/usr/bin/env python3
"""List tests that failed at first and passed on xcodebuild's automatic retry.

Reads the JSON from `xcrun xcresulttool get test-results tests --path <bundle>`
and prints a Markdown section for $GITHUB_STEP_SUMMARY. With
`-retry-tests-on-failure`, a retried test case gets one "Repetition" child per
run; a case whose final result is "Passed" but which has a failed repetition
passed only on retry, so it is flaky and worth fixing.

Usage: xcresult-retried-tests.py <title> <tests.json>
"""
import json
import sys


def walk(node, path, found):
    name = node.get("name", "")
    if node.get("nodeType") == "Test Case":
        repetitions = [c for c in node.get("children", []) if c.get("nodeType") == "Repetition"]
        failed = [r for r in repetitions if r.get("result") == "Failed"]
        if node.get("result") == "Passed" and failed:
            found.append((" / ".join(path + [name]), len(repetitions)))
        return
    for child in node.get("children", []):
        walk(child, path + ([name] if node.get("nodeType") in ("Test Suite", "Unit test bundle", "UI test bundle") else []), found)


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    title, path = sys.argv[1], sys.argv[2]
    with open(path, encoding="utf-8") as handle:
        tree = json.load(handle)
    found: list[tuple[str, int]] = []
    for node in tree.get("testNodes", []):
        walk(node, [], found)
    if not found:
        print(f"### {title}: no test needed a retry\n")
        return 0
    print(f"### {title}: {len(found)} test(s) passed only on retry\n")
    print("These are flaky. The run passed, but please fix them:\n")
    for name, runs in found:
        print(f"- `{name}` ({runs} runs)")
        print(f"::warning title=Flaky test ({title})::{name} failed, then passed on retry", file=sys.stderr)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
