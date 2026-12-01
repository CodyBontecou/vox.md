"""Logic tests for the in-browser Obsidian Dataview query builder."""
from html import unescape
from pathlib import Path
import json
import re
import shutil
import subprocess
import unittest

GUIDE = Path(__file__).resolve().parents[2]/'website-content/guides/obsidian-dataview-query-builder.html'

HARNESS = r'''
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const source = /<script>([\s\S]*)<\/script>/.exec(html)[1];
const window = {};
vm.runInNewContext(source, {window, document: {getElementById() { return null; }}});
const api = window.voxDataview;
const codes = (issues) => issues.map(i => i.level + ':' + i.code).join(',');
const S = (o) => Object.assign(api.blank(), o);
const F = (kind, value, o) => Object.assign({kind, value, neg: false, join: 'and'}, o || {});
const W = (field, op, vkind, value, offset) => ({cmd: 'WHERE', field, op, vkind, value: value || '', offset: offset || ''});
const lines = (o) => api.build(S(o)).lines;
const eq = (a, b) => assert.equal(JSON.stringify(a), JSON.stringify(b));

// Structure.
eq(lines({}), ['TABLE']);
eq(lines({type: 'LIST', withoutId: true, listExpr: 'file.name'}), ['LIST WITHOUT ID file.name']);
eq(lines({type: 'TASK', withoutId: true}), ['TASK']);
eq(lines({columns: [{expr: 'status', as: 'State'}, {expr: 'file.mtime', as: ''}, {expr: '', as: ''}]}), ['TABLE status AS "State", file.mtime']);
eq(lines({type: 'CALENDAR', calField: 'file.day'}), ['CALENDAR file.day']);
// FROM forms.
eq(lines({from: [F('tag', '#meeting')]}), ['TABLE', 'FROM #meeting']);
eq(lines({from: [F('folder', '"Daily/Sub/"')]}), ['TABLE', 'FROM "Daily/Sub"']);
eq(lines({from: [F('file', 'Home/Dashboard')]}), ['TABLE', 'FROM "Home/Dashboard"']);
eq(lines({from: [F('incoming', 'Note')]}), ['TABLE', 'FROM [[Note]]']);
eq(lines({from: [F('outgoing', '[[Note]]')]}), ['TABLE', 'FROM outgoing([[Note]])']);
eq(lines({from: [F('current')]}), ['TABLE', 'FROM [[]]']);
eq(lines({from: [F('tag', 'food'), F('tag', 'fastfood', {neg: true})]}), ['TABLE', 'FROM #food and !#fastfood']);
eq(lines({from: [F('tag', 'a'), F('folder', 'B', {join: 'or'}), F('tag', 'c')]}), ['TABLE', 'FROM (#a or "B") and #c']);
eq(lines({from: [F('tag', 'two words')]}), ['TABLE']);
// WHERE values.
eq(lines({cmds: [W('file.folder', '=', 'text', 'Inbox')]}).slice(1), ['WHERE file.folder = "Inbox"']);
eq(lines({cmds: [W('file.tags', 'contains', 'text', 'meeting')]}).slice(1), ['WHERE contains(file.tags, "#meeting")']);
eq(lines({cmds: [W('file.name', '!contains', 'text', 'draft')]}).slice(1), ['WHERE !contains(file.name, "draft")']);
eq(lines({cmds: [W('pages', '>', 'number', '10')]}).slice(1), ['WHERE pages > 10']);
eq(lines({cmds: [W('file.ctime', '>=', 'date', '2026-12-01')]}).slice(1), ['WHERE file.ctime >= date(2026-12-01)']);
eq(lines({cmds: [W('file.mtime', '>=', 'relative', 'today', '-7')]}).slice(1), ['WHERE file.mtime >= date(today) - dur(7 days)']);
eq(lines({cmds: [W('due', '<', 'relative', 'today', '1')]}).slice(1), ['WHERE due < date(today) + dur(1 day)']);
eq(lines({cmds: [W('completed', 'true')]}).slice(1), ['WHERE completed']);
eq(lines({cmds: [W('completed', 'false')]}).slice(1), ['WHERE !completed']);
let r = api.build(S({cmds: [W('file.ctime', '>', 'text', '2026-12-01')]}));
assert.match(codes(r.issues), /warn:w-date-string/);
r = api.build(S({cmds: [W('file.ctime', '>', 'date', '2026-02-30'), W('x', '=', 'text', 'a"b'), W('n', '=', 'number', 'ten'), W('', '=', 'text', 'a'), W('my field', '=', 'text', 'a')]}));
eq(r.lines, ['TABLE']);
assert.match(codes(r.issues), /w-date-bad/); assert.match(codes(r.issues), /w-quote/); assert.match(codes(r.issues), /w-number-bad/); assert.match(codes(r.issues), /w-name-space/);
// SORT, GROUP BY, FLATTEN, LIMIT, order.
eq(lines({cmds: [{cmd: 'SORT', field: 'status', dir: 'ASC'}, {cmd: 'SORT', field: 'file.name', dir: 'DESC'}]}).slice(1), ['SORT status ASC, file.name DESC']);
eq(lines({cmds: [{cmd: 'SORT', field: 'a', dir: 'ASC'}, W('b', 'true'), {cmd: 'SORT', field: 'c', dir: 'DESC'}]}).slice(1), ['SORT a ASC', 'WHERE b', 'SORT c DESC']);
eq(lines({cmds: [{cmd: 'FLATTEN', field: 'authors', as: ''}, {cmd: 'FLATTEN', field: 'file.tags', as: 'tag'}, {cmd: 'GROUP BY', field: 'tag'}, {cmd: 'LIMIT', n: '5'}]}).slice(1), ['FLATTEN authors', 'FLATTEN (file.tags) AS tag', 'GROUP BY tag', 'LIMIT 5']);
r = api.build(S({cmds: [{cmd: 'LIMIT', n: '0'}, {cmd: 'LIMIT', n: 'x'}]}));
eq(r.lines, ['TABLE']); assert.match(codes(r.issues), /warn:w-limit/);
assert.match(codes(api.build(S({cmds: [{cmd: 'GROUP BY', field: 'status'}]})).issues), /info:i-rows/);
eq(lines({cmds: [{cmd: 'RAW', text: 'FROM #a\n\nLIMIT 3'}]}), ['TABLE', 'FROM #a', 'LIMIT 3']);
assert.equal(api.build(S({from: [F('tag', 'a')]})).output, '```dataview\nTABLE\nFROM #a\n```');
// Checker: the five required mistakes, each alone.
const c = (q) => codes(api.check(q));
assert.match(c('WHERE x = 1'), /error:e-no-type/);
assert.match(c(''), /error:e-no-type/);
assert.match(c('FROM #a\nTABLE x'), /error:e-type-first/);
assert.match(c('WHERE x = 1\nLIST'), /error:e-type-first/);
assert.match(c('TABLE x FROM #a FROM #b'), /error:e-two-from/);
assert.match(c('TABLE x\nFROM #a\nFROM "b"'), /error:e-two-from/);
assert.match(c('TABLE x\nWHERE y\nFROM #a'), /error:e-from-late/);
assert.match(c('TABLE x\nSORT y\nFROM #a'), /error:e-from-late/);
assert.match(c('CALENDAR'), /error:e-calendar-field/);
assert.match(c('CALENDAR\nFROM "J"'), /error:e-calendar-field/);
assert.match(c('LIST\nLIST'), /error:e-two-types/);
// Checker: valid queries have no errors or warnings.
for (const q of ['TABLE x FROM #a WHERE y = 1 SORT z DESC LIMIT 5', '```dataview\nLIST\nFROM "A/B"\n```', 'table x\nfrom "A"\nwhere y', 'CALENDAR file.day', 'TASK\nFROM "Daily"\nWHERE !completed\nGROUP BY file.link', 'LIST WITHOUT ID length(rows) + " pages of type " + key GROUP BY type', 'TABLE a\nFROM [[]] and !#x\nSORT a ASC, b DESC', 'LIST WHERE contains(file.name, "FROM TABLE")', 'TABLE x\nFROM outgoing([[Home]])\nFLATTEN (file.tags) AS tag']) {
  assert.ok(!/error|warn/.test(c(q)), q + ' => ' + c(q));
}
// Checker: other rules.
assert.match(c('LIST FROM Daily/Sub'), /warn:w-from-unquoted/);
assert.match(c('LIST WHERE file.ctime > "2026-01-01"'), /warn:w-date-string/);
assert.match(c('TABLE file.link\nGROUP BY status'), /warn:w-rows/);
assert.ok(!/w-rows/.test(c('TABLE WITHOUT ID rows.file.link\nGROUP BY status')));
assert.match(c('not done\ndue today'), /warn:w-tasks-syntax/);
assert.match(c('```tasks\nnot done\n```'), /warn:w-tasks-fence/);
assert.match(c('TABLE x\nLIMIT'), /error:e-empty-cmd/);
assert.match(c('TABLE x\nLIMIT ten'), /warn:w-limit-num/);
assert.match(c('CALENDAR file.day\nSORT file.day'), /warn:w-calendar-nosort/);
assert.match(c('TABLE WITHOUT ID'), /warn:w-noid-empty/);
assert.match(c('TABLE x WHERE y = "a'), /warn:w-unbalanced/);
assert.match(c('LIST WHERE completed'), /info:i-task-field/);
// Builder output is always clean for the examples.
for (const k of Object.keys(api.examples)) {
  const res = api.build(api.examples[k].state);
  assert.ok(!/warn|error/.test(codes(res.issues)), k + ' ' + codes(res.issues));
  assert.equal(res.explain.length, res.lines.length, k);
}
'''

DUMP = r'''
const fs = require('node:fs');
const vm = require('node:vm');
const source = /<script>([\s\S]*)<\/script>/.exec(fs.readFileSync(process.argv[1], 'utf8'))[1];
const window = {};
vm.runInNewContext(source, {window, document: {getElementById() { return null; }}});
const out = {shortest: window.voxDataview.build(window.voxDataview.shortest).output};
for (const k of Object.keys(window.voxDataview.examples)) out[k] = window.voxDataview.build(window.voxDataview.examples[k].state).output;
process.stdout.write(JSON.stringify(out));
'''


@unittest.skipUnless(shutil.which('node'), 'Node is required for website JavaScript tests')
class DataviewQueryBuilderTests(unittest.TestCase):
    def test_builder_logic(self):
        result = subprocess.run(['node','-e',HARNESS,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)

    def test_static_examples_match_builder(self):
        result = subprocess.run(['node','-e',DUMP,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stderr)
        built = json.loads(result.stdout)
        html = GUIDE.read_text()
        block = re.search(r'<pre class="guide-code" id="default-query"><code>(.*?)</code>',html,re.S).group(1)
        self.assertEqual(unescape(block).rstrip('\n'),built['shortest'])
        ids = ('meeting','tasks','done','inbox','backlinks','reading','calendar','count','nolink','flatten')
        for key in ids:
            block = re.search(r'<pre class="guide-code" id="example-%s"><code>(.*?)</code>'%key,html,re.S).group(1)
            self.assertEqual(unescape(block).rstrip('\n'),built[key],key)
        self.assertEqual(len(re.findall(r'id="example-',html)),10)

    def test_page_makes_no_network_requests(self):
        script = re.search(r'<script>(.*)</script>',GUIDE.read_text(),re.S).group(1)
        for needle in ('fetch(','XMLHttpRequest','sendBeacon','WebSocket','http://','https://','localStorage'):
            self.assertNotIn(needle,script)

    def test_every_docs_link_is_an_official_page(self):
        html = GUIDE.read_text()
        for url in re.findall(r'href="(https://blacksmithgu\.github\.io/[^"]+)"',html):
            self.assertRegex(url,r'^https://blacksmithgu\.github\.io/obsidian-dataview/(|queries/(structure|query-types|data-commands|dql-js-inline)/(#[\w-]+)?|reference/(sources|literals|functions)/(#[\w-]+)?|annotation/(metadata-pages|metadata-tasks)/|api/intro/)$')
        base = re.search(r'id="dq-docs-base" data-href="([^"]+)"',html).group(1)
        self.assertEqual(base,'https://blacksmithgu.github.io/obsidian-dataview/')
        script = re.search(r'<script>(.*)</script>',html,re.S).group(1)
        for path in re.findall(r"'((?:queries|reference)/[^']+)'",script):
            self.assertRegex(path,r'^(queries/(structure/|query-types/#(table|table-without-id|list|list-without-id|task|calendar)|data-commands/#(from|where|sort|group-by|flatten|limit))|reference/(literals/#dates|functions/#containsobjectliststring-value))$')


if __name__ == '__main__':
    unittest.main()
