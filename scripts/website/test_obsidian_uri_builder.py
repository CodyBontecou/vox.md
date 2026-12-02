"""Logic tests for the in-browser Obsidian URI builder."""
from pathlib import Path
import re
import shutil
import subprocess
import unittest

GUIDE = Path(__file__).resolve().parents[2]/'website-content/guides/obsidian-uri-builder.html'

HARNESS = r'''
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const source = /<script>([\s\S]*)<\/script>/.exec(html)[1];
const window = {};
vm.runInNewContext(source, {window, document: {getElementById() { return null; }}});
const api = window.voxUri;
const ids = (r) => Array.from(r.warnings, (w) => w.id);

// Encoding.
let r = api.build({action: 'open', vault: 'My Vault', file: 'Projects/Roadmap', paneType: 'tab'});
assert.equal(r.uri, 'obsidian://open?vault=My%20Vault&file=Projects%2FRoadmap&paneType=tab');
assert.equal(r.shorthand, 'obsidian://vault/My%20Vault/Projects/Roadmap');
assert.equal(api.build({action: 'open', vault: 'v', file: 'a/b c', shorthand: true}).output, 'obsidian://vault/v/a/b%20c');
assert.equal(api.encode("a(b)!'*#"), 'a%28b%29%21%27%2A%23');
// Heading and block targets.
assert.equal(api.build({action: 'open', vault: 'v', file: 'Note', targetHeading: 'My Heading'}).uri, 'obsidian://open?vault=v&file=Note%23My%20Heading');
assert.equal(api.build({action: 'open', vault: 'v', file: 'Note', targetBlock: '^abc'}).uri, 'obsidian://open?vault=v&file=Note%23%5Eabc');
assert.ok(ids(api.build({action: 'open', vault: 'v', file: 'Note #1'})).includes('warn-hash-file'));
assert.ok(ids(api.build({action: 'open', vault: 'v', file: 'N', targetHeading: 'a', targetBlock: 'b'})).includes('warn-two-targets'));
// Parameters that do not belong to an action are not written.
assert.equal(api.build({action: 'choose-vault', vault: 'v', file: 'x'}).uri, 'obsidian://choose-vault');
assert.equal(api.build({action: 'open', vault: 'v', file: 'x', content: 'c', append: true}).uri, 'obsidian://open?vault=v&file=x');
// Warnings.
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', heading: 'H'})), ['warn-heading-mode']);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', spacing: 'inline'})), ['warn-spacing-mode']);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', append: true, prepend: true})), ['warn-both-modes']);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', append: true, overwrite: true})), ['warn-overwrite-mode']);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', overwrite: true})), []);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', content: 'a', clipboard: true})), ['warn-content-clipboard']);
assert.deepEqual(ids(api.build({action: 'open', vault: 'v', path: '/x/y.md'})), ['warn-path']);
assert.deepEqual(ids(api.build({action: 'new', vault: 'v', name: 'n', append: true, heading: 'H', spacing: 'newline'})), []);
assert.ok(api.build({action: 'daily', vault: 'v'}).notes.some((n) => n.id === 'note-daily'));
assert.ok(api.build({action: 'unique', vault: 'v'}).notes.some((n) => n.id === 'note-unique'));
// Markdown and HTML output.
r = api.build({action: 'search', vault: 'v', query: 'a&b', label: 'Find [x] <b>'});
assert.equal(r.markdown, '[Find \\[x\\] <b>](obsidian://search?vault=v&query=a%26b)');
assert.equal(r.html, '<a href="obsidian://search?vault=v&amp;query=a%26b">Find [x] &lt;b&gt;</a>');

// Parser.
let p = api.parse('obsidian://new?vault=My%20Vault&file=Inbox&content=%2D%20%5B%20%5D%20x&heading=Inbox');
assert.equal(p.action, 'new');
assert.deepEqual(Array.from(p.params, (x) => [x.key, x.value]), [['vault', 'My Vault'], ['file', 'Inbox'], ['content', '- [ ] x'], ['heading', 'Inbox']]);
assert.deepEqual(ids(p), ['warn-heading-mode']);
assert.ok(ids(api.parse('obsidian://open?vault=v&file=Note#Heading')).includes('warn-raw-hash'));
assert.ok(ids(api.parse('obsidian://open?vault=my vault')).includes('warn-raw-space'));
assert.ok(ids(api.parse('obsidian://open?vault=a&vault=b')).includes('warn-duplicate'));
assert.ok(ids(api.parse('obsidian://open?vault=%E0%A4%A')).includes('warn-bad-encoding'));
assert.ok(ids(api.parse('obsidian://nope?x=1')).includes('warn-unknown-action'));
assert.ok(ids(api.parse('obsidian://open?vault=v&content=x')).includes('warn-unknown-param'));
assert.ok(ids(api.parse('obsidian://open?vault=v&paneType=sideways')).includes('warn-panetype'));
assert.deepEqual(ids(api.parse('https://example.com')), ['not-obsidian']);
assert.equal(api.parse('obsidian://vault/My%20Vault/Projects/Road%20map').map.file, 'Projects/Road map');
assert.equal(api.parse('obsidian://vault/My%20Vault/a').action, 'open');
assert.equal(api.parse('obsidian:///home/me/vault/n.md').map.path, '/home/me/vault/n.md');
assert.equal(api.parse('obsidian://choose-vault').params.length, 0);

// Every preset decodes back to the values it was built from, with no warnings.
assert.equal(api.presets.length, 5);
api.presets.forEach((preset) => {
  const built = api.build(preset.o);
  assert.deepEqual(ids(built), [], preset.id);
  const parsed = api.parse(built.uri);
  assert.deepEqual(ids(parsed), [], preset.id);
  assert.equal(parsed.action, preset.o.action);
  const back = api.toOptions(parsed);
  Object.keys(preset.o).forEach((k) => assert.equal(back[k], preset.o[k], preset.id + ':' + k));
  assert.equal(api.build(back).uri, built.uri);
});
'''


class ObsidianUriBuilderTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'node is required')
    def test_builder_and_parser_logic(self):
        result = subprocess.run(['node', '-e', HARNESS, str(GUIDE)], text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout+result.stderr)

    def test_static_example_matches_tool(self):
        html = GUIDE.read_text()
        block = re.search(r'<pre class="guide-code" id="default-uri"><code>(.*?)</code>', html, re.S).group(1)
        self.assertEqual(block, 'obsidian://open?vault=My%20Vault&amp;file=Projects%2FRoadmap&amp;paneType=tab')

    def test_page_makes_no_network_requests(self):
        script = re.search(r'<script>(.*)</script>', GUIDE.read_text(), re.S).group(1)
        for needle in ('fetch(', 'XMLHttpRequest', 'sendBeacon', 'WebSocket', 'http://', 'https://', 'localStorage'):
            self.assertNotIn(needle, script)


if __name__ == '__main__':
    unittest.main()
