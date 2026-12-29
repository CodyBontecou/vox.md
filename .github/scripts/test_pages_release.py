import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('release', Path(__file__).with_name('check-pages-release.py'))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

class ReleaseBoundaryTests(unittest.TestCase):
    def test_only_managed_beacon_is_ignored(self):
        beacon = '<script defer src="https://static.cloudflareinsights.com/beacon.min.js/test"></script>'
        self.assertEqual(release.normalize_html('<main>Body</main>' + beacon), '<main>Body</main>')
        other = '<script src="https://example.org/changed.js"></script>'
        self.assertIn(other, release.normalize_html(other))

    def test_sitemap_cannot_escape_origin_or_artifact(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'index.html').write_text('site')
            self.assertEqual(release.local_page(root, 'https://site.test/', 'https://site.test'), root / 'index.html')
            for url in ['https://other.test/', 'https://site.test/../outside', 'https://site.test/?q=secret']:
                with self.subTest(url=url), self.assertRaises(ValueError):
                    release.local_page(root, url, 'https://site.test')

    def test_pages_missing_from_the_sitemap_are_still_verified(self):
        from types import SimpleNamespace
        origin = 'https://site.test'
        def html(url):
            return f'<link rel="canonical" href="{url}">'
        files = {'index.html': '/', 'about.html': '/about', 'da/index.html': '/da/', 'da/about.html': '/da/about'}
        sitemap = f'<urlset><url><loc>{origin}/</loc></url><url><loc>{origin}/about</loc></url></urlset>'
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'da').mkdir()
            for name, path in files.items():
                (root / name).write_text(html(origin + path))
            for name in ('404.html', 'da/404.html'):
                (root / name).write_text('missing')
            (root / 'sitemap.xml').write_text(sitemap)
            live = {origin + path: html(origin + path) for path in files.values()}
            live[origin + '/sitemap.xml'] = sitemap
            self.assertEqual(sorted(release.artifact_urls(root, origin)), sorted(origin + p for p in files.values()))
            class Headers(dict):
                def get_content_type(self): return 'text/html'
            args = SimpleNamespace(site=root, base_url=origin, canonical_origin=None, preview=False, private_tools=False)
            original = release.fetch
            release.fetch = lambda url, accept='text/html': (Headers(), live[url].encode())
            try:
                self.assertIn('Verified 4 canonical HTML pages', release.verify(args))
                live[origin + '/da/about'] += 'stale'
                with self.assertRaisesRegex(ValueError, 'Live HTML differs.*/da/about'):
                    release.verify(args)
            finally:
                release.fetch = original

    def test_fresh_deployment_404_is_retried_but_other_errors_are_not(self):
        from urllib.error import HTTPError
        calls = []
        def flaky(url, accept='text/html'):
            calls.append(url)
            if len(calls) < 3:
                raise HTTPError(url, 404, 'Not Found', {}, None)
            return {}, b'ok'
        original_once, original_sleep = release.fetch_once, release.time.sleep
        release.fetch_once, release.time.sleep = flaky, lambda _: None
        try:
            self.assertEqual(release.fetch('https://example.pages.dev/'), ({}, b'ok'))
            self.assertEqual(len(calls), 3)
            def forbidden(url, accept='text/html'):
                raise HTTPError(url, 403, 'Forbidden', {}, None)
            release.fetch_once = forbidden
            with self.assertRaises(HTTPError):
                release.fetch('https://example.pages.dev/')
        finally:
            release.fetch_once, release.time.sleep = original_once, original_sleep


    def test_sitemap_url_that_redirects_is_rejected(self):
        class Response:
            status = 200
            headers = {}
            def __init__(self, final): self.final = final
            def geturl(self): return self.final
            def read(self): return b'ok'
            def __enter__(self): return self
            def __exit__(self, *_): return False
        original = release.urlopen
        try:
            release.urlopen = lambda request, timeout: Response('https://site.test/privacy')
            with self.assertRaisesRegex(ValueError, 'Unexpected redirect'):
                release.fetch_once('https://site.test/privacy.html')
            self.assertEqual(release.fetch_once('https://site.test/privacy'), ({}, b'ok'))
        finally:
            release.urlopen = original


class RetryTests(unittest.TestCase):
    def fake_time(self):
        now = [0.0]
        return (lambda: now[0]), (lambda seconds: now.__setitem__(0, now[0] + seconds))

    def test_stale_live_site_is_rechecked_until_it_matches(self):
        clock, sleep = self.fake_time()
        results = [ValueError('Live HTML differs'), ValueError('Live HTML differs'), 'Verified']
        def check():
            result = results.pop(0)
            if isinstance(result, Exception):
                raise result
            return result
        self.assertEqual(release.retry_until(check, 60, clock=clock, sleep=sleep), 'Verified')
        self.assertEqual(clock(), 20)

    def test_persistent_mismatch_still_fails_after_the_budget(self):
        clock, sleep = self.fake_time()
        calls = []
        def check():
            calls.append(clock())
            raise ValueError('Live HTML differs from the validated artifact')
        with self.assertRaisesRegex(ValueError, 'differs'):
            release.retry_until(check, 25, clock=clock, sleep=sleep)
        self.assertEqual(calls, [0, 10, 20, 25])

    def test_no_budget_means_a_single_check(self):
        calls = []
        def check():
            calls.append(1)
            raise ValueError('differs')
        with self.assertRaises(ValueError):
            release.retry_until(check, 0, sleep=lambda s: self.fail('slept'))
        self.assertEqual(calls, [1])

    def test_a_connection_dropped_mid_response_is_retried(self):
        from http.client import IncompleteRead
        clock, sleep = self.fake_time()
        results = [IncompleteRead(b'partial'), ConnectionResetError('reset'), 'Verified']
        def check():
            result = results.pop(0)
            if isinstance(result, Exception):
                raise result
            return result
        self.assertEqual(release.retry_until(check, 60, clock=clock, sleep=sleep), 'Verified')

    def test_unexpected_errors_are_not_retried(self):
        def check():
            raise KeyError('bug')
        with self.assertRaises(KeyError):
            release.retry_until(check, 60, sleep=lambda s: self.fail('slept'))


if __name__ == '__main__':
    unittest.main()
