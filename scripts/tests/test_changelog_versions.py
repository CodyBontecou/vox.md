import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    'check_changelog_versions', Path(__file__).resolve().parents[1] / 'check-changelog-versions.py')
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

IOS = '# Changelog\n\nHeader mentions `## [Unreleased]` inline only.\n\n## [3.0.5]\n\n### Added\n\n- New.\n\n## [3.0.4] - 2026-11-21\n\n### Fixed\n\n- Old.\n'
ANDROID = '# Changelog\n\n## [3.0.4] - 2026-11-21\n\n### Changed\n\n- Thing.\n'


class ChangelogVersionCheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.write('Voxboard.xcodeproj/project.pbxproj', '"MARKETING_VERSION" = "3.0";\n"MARKETING_VERSION" = "3.0";\n')
        self.write('apps/android/app/build.gradle.kts', 'android {\n    defaultConfig {\n        versionName = "3.0.4"\n    }\n}\n')
        self.write('Voxboard/CHANGELOG.md', IOS)
        self.write('apps/android/CHANGELOG.android.md', ANDROID)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def tag(self, *names):
        git = ['git', '-C', str(self.root), '-c', 'user.name=t', '-c', 'user.email=t@example.com']
        subprocess.run(git + ['commit', '-q', '--allow-empty', '-m', 'x'], check=True)
        for name in names:
            subprocess.run(git + ['tag', name], check=True)

    def test_newest_ios_tag_is_the_current_version(self):
        self.tag('testflight/3.0.4-202611200102', 'testflight/3.0.5-202612012150', 'v2.14', 'android/v9.9.9')
        self.assertEqual(check.ios_version(self.root, None)[0], '3.0.5')
        self.assertEqual(check.run(self.root), [])

    def test_missing_entry_says_what_to_add(self):
        self.tag('testflight/3.0.6-202612030000')
        errors = check.run(self.root)
        self.assertEqual(len(errors), 1)
        self.assertIn('Voxboard/CHANGELOG.md has no `## [3.0.6]` entry; add release notes for 3.0.6 (date optional)', errors[0])
        self.assertIn('testflight/3.0.6-*', errors[0])

    def test_unreleased_heading_fails(self):
        self.write('apps/android/CHANGELOG.android.md', '# Changelog\n\n## [Unreleased]\n\n- Soon.\n\n' + ANDROID.split('\n\n', 1)[1])
        self.write('Voxboard/CHANGELOG.de.md', '## [Unreleased]\n')
        errors = check.run(self.root)
        self.assertTrue(any('CHANGELOG.android.md has a `## [Unreleased]` heading' in e for e in errors))
        self.assertTrue(any('Voxboard/CHANGELOG.de.md has a `## [Unreleased]` heading' in e for e in errors))

    def test_android_version_name_needs_an_entry(self):
        self.tag('testflight/3.0.5-202612012150')
        self.write('apps/android/app/build.gradle.kts', 'versionName = "3.0.5"\n')
        errors = check.run(self.root)
        self.assertEqual(errors, [
            'apps/android/CHANGELOG.android.md has no `## [3.0.5]` entry; add release notes for 3.0.5 '
            '(date optional). 3.0.5 is the Android app version (versionName in apps/android/app/build.gradle.kts).'
        ])

    def test_marketing_version_without_tags_matches_numerically(self):
        # No tags: MARKETING_VERSION 3.0 is satisfied by `## [3.0.0]`.
        self.write('Voxboard/CHANGELOG.md', '## [3.0.0] - 2026-11-14\n\n- Redesign.\n')
        self.assertEqual(check.ios_version(self.root, None)[0], '3.0')
        self.assertEqual(check.run(self.root), [])

    def test_release_train_version_wins(self):
        self.tag('testflight/3.0.5-202612012150')
        (self.root / '.isobot-release/version/3.0.6').mkdir(parents=True)
        version, source = check.ios_version(self.root, None)
        self.assertEqual(version, '3.0.6')
        self.assertIn('release train', source)
        self.assertEqual(check.ios_version(self.root, '4.0')[0], '4.0')

    def test_undated_and_dated_headings_parse(self):
        self.assertEqual(check.headings('## [3.0.5]\n## [3.0.4] - 2026-11-21\n## 2.0 - x\n### Added\n'),
                         [('3.0.5', None), ('3.0.4', '2026-11-21'), ('2.0', 'x')])


if __name__ == '__main__':
    unittest.main()
