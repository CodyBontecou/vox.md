#!/usr/bin/env python3
"""Check that each bundled What's New changelog has notes for its app's current version.

The apps show `## [X.Y.Z]` entries only up to the running version, so there is no
`## [Unreleased]` section: the next release's notes go straight under its version heading
(the date is optional). This check fails when a changelog

  - has an `## [Unreleased]` heading, or
  - has no entry for the app's current version.

Current versions:

  iOS      `.isobot-release/version/<version>/` when the release train is building that version
           (the train sets MARKETING_VERSION at archive time); otherwise the newest of the
           project's MARKETING_VERSION and the `testflight/<version>-<build>` / `v<version>` tags.
           `--ios-version` overrides both.
  Android  `versionName` in apps/android/app/build.gradle.kts.

Python 3 standard library only; run from anywhere: `python3 scripts/check-changelog-versions.py`.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import sys

IOS_CHANGELOG = 'Voxboard/CHANGELOG.md'
ANDROID_CHANGELOG = 'apps/android/CHANGELOG.android.md'
PBXPROJ = 'Voxboard.xcodeproj/project.pbxproj'
ANDROID_GRADLE = 'apps/android/app/build.gradle.kts'
TRAIN_VERSION_DIR = '.isobot-release/version'

_VERSION = re.compile(r'^\d+(?:\.\d+)*$')
_IOS_TAG = re.compile(r'^(?:testflight/(\d+(?:\.\d+)*)-\d+|v(\d+(?:\.\d+)*))$')


def version_key(version: str) -> tuple[int, ...]:
    """Numeric key that ignores trailing zeros, so 3.0 == 3.0.0 (as the app parsers compare)."""
    parts = [int(part) for part in version.split('.')]
    while len(parts) > 1 and parts[-1] == 0:
        parts.pop()
    return tuple(parts)


def headings(text: str) -> list[tuple[str, str | None]]:
    """`## [3.0.4] - 2026-11-21` / `## [3.0.5]` / `## 3.0.4` → (label, date), like the app parsers."""
    result = []
    for line in text.splitlines():
        if not line.startswith('## '):
            continue
        rest = line[3:].strip()
        label, _, date = rest.partition(' - ')
        label = label.strip()
        if label.startswith('['):
            label = label[1:].split(']', 1)[0]
        result.append((label.strip(), date.strip() or None))
    return result


def check_changelog(path: Path, version: str, source: str, root: Path) -> list[str]:
    name = path.relative_to(root).as_posix() if path.is_relative_to(root) else str(path)
    if not path.is_file():
        return [f'{name} is missing']
    errors = []
    entries = headings(path.read_text(encoding='utf-8'))
    if any(label.lower() == 'unreleased' for label, _ in entries):
        errors.append(
            f'{name} has a `## [Unreleased]` heading; put those notes under `## [{version}]` '
            f'(the app hides versions newer than the running one, so no Unreleased section is needed)'
        )
    if not any(_VERSION.match(label) and version_key(label) == version_key(version) for label, _ in entries):
        errors.append(
            f'{name} has no `## [{version}]` entry; add release notes for {version} (date optional). '
            f'{version} is {source}.'
        )
    return errors


def train_version(root: Path) -> str | None:
    directory = root / TRAIN_VERSION_DIR
    if not directory.is_dir():
        return None
    versions = [child.name for child in directory.iterdir() if child.is_dir() and _VERSION.match(child.name)]
    return max(versions, key=version_key) if versions else None


def marketing_version(root: Path) -> str | None:
    text = (root / PBXPROJ).read_text(encoding='utf-8')
    versions = set(re.findall(r'"?MARKETING_VERSION"?\s*=\s*"?([0-9][0-9.]*)"?;', text))
    return max(versions, key=version_key) if versions else None


def release_tags(root: Path) -> list[str]:
    try:
        output = subprocess.run(
            ['git', '-C', str(root), 'tag', '--list', 'testflight/*', 'v*'],
            check=True, capture_output=True, text=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError):
        return []
    versions = []
    for tag in output.split():
        match = _IOS_TAG.match(tag)
        if match:
            versions.append(match.group(1) or match.group(2))
    return versions


def ios_version(root: Path, override: str | None) -> tuple[str, str]:
    if override:
        return override, 'the version passed with --ios-version'
    train = train_version(root)
    if train:
        return train, f'the version the release train is building ({TRAIN_VERSION_DIR}/{train})'
    candidates = []
    marketing = marketing_version(root)
    if marketing:
        candidates.append((marketing, f'MARKETING_VERSION in {PBXPROJ}'))
    tags = release_tags(root)
    if tags:
        newest = max(tags, key=version_key)
        candidates.append((newest, f'the newest iOS release tag (testflight/{newest}-* or v{newest})'))
    if not candidates:
        raise SystemExit(f'cannot determine the iOS app version (no MARKETING_VERSION in {PBXPROJ}, no release tags)')
    # On a tie the tag wins: it names the shipped build.
    return max(reversed(candidates), key=lambda item: version_key(item[0]))


def android_version(root: Path) -> tuple[str, str]:
    text = (root / ANDROID_GRADLE).read_text(encoding='utf-8')
    match = re.search(r'^\s*versionName\s*=\s*"([^"]+)"', text, flags=re.M)
    if match is None:
        raise SystemExit(f'cannot find versionName in {ANDROID_GRADLE}')
    return match.group(1), f'versionName in {ANDROID_GRADLE}'


def run(root: Path, ios_override: str | None = None) -> list[str]:
    errors = []
    version, source = ios_version(root, ios_override)
    errors += check_changelog(root / IOS_CHANGELOG, version, f'the iOS app version ({source})', root)
    version, source = android_version(root)
    errors += check_changelog(root / ANDROID_CHANGELOG, version, f'the Android app version ({source})', root)
    # Translations never carry an Unreleased section either.
    for pattern in ('Voxboard/CHANGELOG.*.md', 'apps/android/CHANGELOG.android.*.md'):
        for path in sorted(root.glob(pattern)):
            if any(label.lower() == 'unreleased' for label, _ in headings(path.read_text(encoding='utf-8'))):
                errors.append(f'{path.relative_to(root).as_posix()} has a `## [Unreleased]` heading; use the version heading')
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--ios-version', help='the iOS version being built (overrides tags and MARKETING_VERSION)')
    args = parser.parse_args(argv)
    errors = run(args.root.resolve(), args.ios_version)
    if errors:
        print('Changelog version check failed:', file=sys.stderr)
        for error in errors:
            print(f'  - {error}', file=sys.stderr)
        return 1
    print('Changelog version check passed.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
