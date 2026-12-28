"""Logic tests for the in-browser Obsidian URI builder and checker."""
from pathlib import Path
import html as htmllib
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
const api = window.voxObsidianUri;
const P = api.preset;
const ids = (u) => api.parse(u).issues.map(i => i.id).sort().join(',');

// Encoding.
assert.equal(api.enc('Folder/My Note#Heading'), 'Folder%2FMy%20Note%23Heading');
assert.equal(api.enc('Note#^block'), 'Note%23%5Eblock');
assert.equal(api.enc('a&b (c)*!\'☕'), 'a%26b%20%28c%29%2A%21%27%E2%98%95');
assert.equal(api.build(P({action: 'open', fileOpen: 'Folder/My Note', linkKind: 'heading', linkTarget: 'Heading'})),
  'obsidian://open?vault=My%20Vault&file=Folder%2FMy%20Note%23Heading');
assert.equal(api.build(P({action: 'open', fileOpen: 'N', linkKind: 'block', linkTarget: 'abc'})),
  'obsidian://open?vault=My%20Vault&file=N%23%5Eabc');
// Shorthand.
assert.equal(api.build(P({action: 'short-vault', vault: 'my vault', fileOpen: 'Folder/my note', linkKind: 'heading', linkTarget: 'H 1'})),
  'obsidian://vault/my%20vault/Folder/my%20note%23H%201');
assert.equal(api.build(P({action: 'short-path', path: '/absolute/path/to/my note'})), 'obsidian:///absolute/path/to/my%20note');
// Mode rules: heading/spacing only with append; overwrite only without.
assert.equal(api.build(P({action: 'new', fileNew: 'A', heading: 'H', spacing: 'inline', overwrite: true})), 'obsidian://new?vault=My%20Vault&file=A&overwrite');
assert.equal(api.build(P({action: 'new', fileNew: 'A', mode: 'prepend', heading: 'H', spacing: 'inline', overwrite: true})),
  'obsidian://new?vault=My%20Vault&file=A&prepend&heading=H&spacing=inline');
// Clipboard replaces content; unique has no append.
assert.equal(api.build(P({action: 'new', name: 'N', content: 'x', clipboard: true})), 'obsidian://new?vault=My%20Vault&name=N&clipboard');
assert.equal(api.build(P({action: 'unique', content: 'x', mode: 'append', paneType: 'tab'})), 'obsidian://unique?vault=My%20Vault&paneType=tab&content=x');
assert.equal(api.build(P({action: 'search', query: 'tag:#a'})), 'obsidian://search?vault=My%20Vault&query=tag%3A%23a');
assert.equal(api.build(P({action: 'search', vault: ''})), 'obsidian://search');
assert.equal(api.build(P({action: 'choose-vault'})), 'obsidian://choose-vault');
assert.equal(api.build(P({action: 'daily', mode: 'append', 'x-success': 'shortcuts://'})), 'obsidian://daily?vault=My%20Vault&append&x-success=shortcuts%3A%2F%2F');

// Every action's built links round-trip through the decoder unchanged and raise no issues.
const samples = [
  P({action: 'open', fileOpen: 'a/b', paneType: 'split'}), P({action: 'open', path: '/x/y z'}),
  P({action: 'new', name: 'n', content: 'l1\nl2 & 100%', silent: true, 'x-success': 'a://b?c=d&e=f'}),
  P({action: 'daily', mode: 'append', heading: 'Log #1', spacing: 'newline', content: '- ☕'}),
  P({action: 'unique', content: 'q', 'x-success': 'x://y'}), P({action: 'search', query: 'tag:#a b'}),
  P({action: 'choose-vault'}), P({action: 'short-vault', fileOpen: 'F/é'}), P({action: 'short-path', path: '/a b/c'}),
  ...Object.values(api.presets),
];
for (const s of samples) {
  const uri = api.build(s);
  assert.equal(api.canonical(api.parse(uri)), uri, uri);
  assert.equal(ids(uri), '', uri);
}
const parsed = api.parse('obsidian://new?vault=My%20Vault&file=Folder%2FMy%20Note%23Heading');
assert.equal(parsed.params[1].value, 'Folder/My Note#Heading');

// Checker: each documented mistake.
assert.equal(ids('obsidian://new?file=a&heading=H'), 'heading-needs-append');
assert.equal(ids('obsidian://daily?spacing=inline'), 'spacing-needs-append');
assert.equal(ids('obsidian://new?file=a&append&overwrite'), 'overwrite-with-append');
assert.equal(ids('obsidian://open?path=%2Fa%2Fb&vault=V'), 'path-overrides');
assert.equal(ids('obsidian://open?vault=V&file=a&paneType=window'), 'pane-window');
assert.equal(ids('obsidian://open?vault=V&file=a/b'), 'unencoded-slash');
assert.equal(ids('obsidian://open?vault=V&file=a#b'), 'unencoded-hash');
assert.equal(ids('obsidian://new?content=a&clipboard'), 'content-and-clipboard');
assert.equal(ids('obsidian://nope?vault=V'), 'unknown-action');
assert.equal(ids('obsidian://adv-uri?vault=V&filepath=a'), 'adv-uri');
assert.equal(ids('https://example.com'), 'no-scheme');
assert.equal(ids('obsidian://open?file=a%'), 'bad-encoding');
assert.equal(ids('obsidian://open?file=a b'), 'unencoded-space');
assert.equal(ids('obsidian://unique?append'), 'unknown-param');
assert.equal(ids('obsidian://new?name=a&file=b'), 'file-overrides-name');
assert.equal(ids('obsidian://vault/V/a#b'), 'unencoded-hash');
assert.equal(ids('obsidian://vault/V/a/b%20c'), '');
assert.equal(ids('obsidian://OPEN?vault=V&paneType=tab'), '');
assert.equal(ids('obsidian://choose-vault'), '');
assert.equal(api.parse('obsidian://vault/my%20vault/a/b%20c').note, 'a/b c');
assert.equal(api.parse('obsidian:///abs/my%20note').path, '/abs/my note');
// Documented actions and parameters only.
assert.equal(Object.keys(api.actions).join(','), 'open,new,daily,unique,search,choose-vault,hook-get-address');
assert.equal(api.actions.daily.join(','), api.actions.new.join(','));
'''


@unittest.skipUnless(shutil.which('node'), 'Node is required for website JavaScript tests')
class UriBuilderTests(unittest.TestCase):
    def test_uri_logic(self):
        result = subprocess.run(['node','-e',HARNESS,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)

    def test_static_examples_match_tool(self):
        text = GUIDE.read_text()
        block = re.search(r'<pre class="guide-code" id="default-uri"><code>(.*?)</code>',text,re.S).group(1)
        preset = re.search(r'data-preset="daily-silent">.*?<code>(.*?)</code>',text,re.S).group(1)
        self.assertEqual(block,preset)
        self.assertEqual(htmllib.unescape(block),'obsidian://daily?vault=My%20Vault&append&heading=Log&content=-%2014%3A30%20Called%20the%20dentist&silent')

    @unittest.skipUnless(shutil.which('node'), 'Node is required')
    def test_static_presets_match_builder(self):
        text = GUIDE.read_text()
        presets = {k:htmllib.unescape(v) for k,v in re.findall(r'data-preset="([^"]+)">.*?<code>(.*?)</code>',text,re.S)}
        self.assertEqual(len(presets),10)
        script = r'''
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const html = fs.readFileSync(process.argv[1], 'utf8');
const window = {};
vm.runInNewContext(/<script>([\s\S]*)<\/script>/.exec(html)[1], {window, document: {getElementById() { return null; }}});
const expected = JSON.parse(process.argv[2]);
for (const [id, uri] of Object.entries(expected)) assert.equal(window.voxObsidianUri.build(window.voxObsidianUri.presets[id]), uri, id);
assert.equal(Object.keys(expected).length, Object.keys(window.voxObsidianUri.presets).length);
'''
        import json
        result = subprocess.run(['node','-e',script,str(GUIDE),json.dumps(presets)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)

    def test_link_label_and_href_are_sanitised(self):
        script = r'''
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const src = /<script>([\s\S]*)<\/script>/.exec(fs.readFileSync(process.argv[1], 'utf8'))[1];
const label = /var label = el\('ou-md-label'\)\.value\.(replace\(.*?\));/.exec(src)[1];
const href = /if \((\/\^obsidian.*?\/)\.test\(uri\)\)/.exec(src)[1];
const esc = (v) => eval('v.' + label);
assert.equal(esc('Open in Obsidian'), 'Open in Obsidian');
assert.equal(esc('a[b]c'), 'a\\[b\\]c');
assert.equal(esc('a\\b'), 'a\\\\b');
assert.equal(esc('\\]'), '\\\\\\]');
const ok = eval(href);
assert.ok(ok.test('obsidian://open?vault=My%20Vault&file=Folder%2FN%23H'));
assert.ok(ok.test('obsidian://vault/v/Folder/n%23H'));
for (const bad of ['javascript:alert(1)', 'obsidian://x"onclick=1', 'obsidian://a b', 'https://x', 'obsidian://<b>', "obsidian://a\\b"]) assert.ok(!ok.test(bad), bad);
'''
        result = subprocess.run(['node','-e',script,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)

    def test_page_makes_no_network_requests(self):
        script = re.search(r'<script>(.*)</script>',GUIDE.read_text(),re.S).group(1)
        for needle in ('fetch(','XMLHttpRequest','sendBeacon','WebSocket','http://','https://','localStorage'):
            self.assertNotIn(needle,script)

    def test_page_says_nothing_is_uploaded(self):
        self.assertIn('nothing you type is uploaded',GUIDE.read_text())


if __name__ == '__main__':
    unittest.main()
