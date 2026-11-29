"""Logic tests for the in-browser Obsidian Tasks query builder."""
from html import unescape
from pathlib import Path
import re
import shutil
import subprocess
import unittest

GUIDE = Path(__file__).resolve().parents[2]/'website-content/guides/obsidian-tasks-query-builder.html'

HARNESS = r'''
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const source = /<script>([\s\S]*)<\/script>/.exec(html)[1];
const window = {};
vm.runInNewContext(source, {window, document: {getElementById() { return null; }}});
const api = window.voxTasks;
const codes = (r) => r.issues.map(i => i.level + ':' + i.code).join(',');
const eq = (a, b) => assert.equal(JSON.stringify(a), JSON.stringify(b));
const S = (o) => Object.assign(api.blank(), o);
const D = (field, cond, date) => ({field, cond, date: date || ''});
const L = (kind, value, neg) => ({kind, value, neg: !!neg});

let r = api.build(S({}));
assert.equal(r.output, '```tasks\nnot done\n```');
// Dates.
r = api.build(S({dates: [D('due', 'today'), D('scheduled', 'on-or-before-today'), D('starts', 'after-date', '2026-12-01'), D('happens', 'this-week'), D('due', 'none'), D('starts', 'none')]}));
eq(r.lines, ['not done', 'due today', 'scheduled on or before today', 'starts after 2026-12-01', 'happens in this week', 'no due date', 'no start date']);
assert.match(codes(r), /warn:w-conflict-date/);
r = api.build(S({dates: [D('due', 'on-date', '2026-02-30')]}));
assert.match(codes(r), /warn:w-date-bad/);
eq(r.lines, ['not done']);
r = api.build(S({dates: [D('due', 'before-date', '')]}));
assert.match(codes(r), /warn:w-empty-value/);
r = api.build(S({status: 'done', dates: [D('done', 'next-month'), D('due', 'before-today')]}));
eq(r.lines, ['done', 'done in next month', 'due before today']);
assert.match(codes(r), /info:i-overdue-done/);
r = api.build(S({dates: [D('done', 'today')]}));
assert.match(codes(r), /warn:w-never-done/);
// Location.
r = api.build(S({locs: [L('path', 'Inbox'), L('folder', 'Daily', true), L('tags', 'todo'), L('heading', 'Tasks'), L('filename', 'x'), L('description', 'call'), L('path', '  ')]}));
eq(r.lines, ['not done', 'path includes Inbox', 'folder does not include Daily', 'tags include #todo', 'heading includes Tasks', 'filename includes x', 'description includes call']);
assert.match(codes(r), /info:i-tag-hash/);
assert.match(codes(r), /warn:w-empty-value/);
// Priority.
r = api.build(S({prios: [{rel: 'above', level: 'none'}, {rel: '', level: 'high'}, {rel: 'not', level: 'low'}, {rel: 'below', level: 'medium'}]}));
eq(r.lines.slice(1), ['priority is above none', 'priority is high', 'priority is not low', 'priority is below medium']);
r = api.build(S({prios: [{rel: '', level: 'high'}, {rel: '', level: 'low'}]}));
assert.match(codes(r), /warn:w-conflict-prio/);
// Boolean mode: OR in capitals with parentheses, status stays on its own line.
r = api.build(S({mode: 'or', locs: [L('path', 'Inbox'), L('tags', '#todo')]}));
eq(r.lines, ['not done', '(path includes Inbox) OR (tags include #todo)']);
r = api.build(S({mode: 'or', locs: [L('path', 'Inbox')], dates: [D('due', 'today'), D('due', 'none')]}));
eq(r.lines, ['not done', '(due today) OR (no due date) OR (path includes Inbox)']);
assert.ok(!/ or | and /.test(r.lines[1]));
assert.ok(!/conflict/.test(codes(r)));
r = api.build(S({mode: 'or', locs: [L('path', 'Inbox')]}));
eq(r.lines, ['not done', 'path includes Inbox']);
assert.match(codes(r), /w-or-single/);
r = api.build(S({mode: 'or', locs: [L('path', 'A (b)'), L('path', 'c')]}));
assert.match(codes(r), /warn:w-paren-end/);
// Sort, group, layout, options.
r = api.build(S({sort1: 'due', sort2: 'priority', sort2r: true, sort3: 'due', group: 'filename', groupr: true, tree: true, noedit: true, nobacklink: true, short: true, limit: '25', explain: true, ignoreGlobal: true}));
eq(r.lines, ['ignore global query', 'not done', 'sort by due', 'sort by priority reverse', 'group by filename reverse', 'show tree', 'hide edit button', 'hide backlink', 'short mode', 'limit 25', 'explain']);
assert.match(codes(r), /i-explain/);
assert.match(codes(r), /w-sort-dup/);
r = api.build(S({limit: '0'}));
assert.match(codes(r), /warn:w-limit/);
r = api.build(S({limit: 'ten'}));
assert.ok(!/limit/.test(r.output));
// Callout.
r = api.build(S({callout: true, calloutType: 'todo', calloutTitle: 'Open tasks', dates: [D('due', 'today')]}));
assert.equal(r.output, '> [!todo] Open tasks\n> ```tasks\n> not done\n> due today\n> ```');
r = api.build(S({callout: true, calloutType: 'bad type!'}));
assert.ok(r.output.startsWith('> [!note]\n'));
// Validation of user lines.
r = api.build(S({extra: '(due today) and (path includes x)'}));
assert.match(codes(r), /warn:w-lower-op/);
r = api.build(S({extra: 'not (path includes x)'}));
assert.match(codes(r), /warn:w-lower-op/);
r = api.build(S({extra: '(due today) AND NOT (path includes x)\nNOT ((path includes work) OR (tags include #home))\n(due today) OR (due tomorrow)'}));
assert.ok(!/warn/.test(codes(r)), codes(r));
assert.equal(r.lines.length, 4);
r = api.build(S({extra: 'path includes a OR path includes b'}));
assert.match(codes(r), /warn:w-no-delim/);
r = api.build(S({extra: '(path includes a OR (path includes b)'}));
assert.match(codes(r), /warn:w-parens/);
r = api.build(S({extra: 'due 25/11/2026\ndue before 2026-1-5\ndue on 2026-11-25'}));
assert.equal(r.issues.filter(i => i.code === 'w-date-format').length, 2);
r = api.build(S({extra: '```tasks'}));
eq(r.lines, ['not done']);
assert.match(codes(r), /i-fence/);
// No filter.
r = api.build(S({status: 'any'}));
assert.match(codes(r), /warn:w-no-filter/);
assert.equal(r.output, '```tasks\n```');
// Presets: no warnings; docs-only instructions.
for (const k of Object.keys(api.presets)) {
  const res = api.build(api.presets[k].state);
  assert.ok(!/warn|error/.test(codes(res)), k + ' ' + codes(res));
}
// Every emitted instruction line is built from the documented spellings.
const ALLOWED = /^(ignore global query|not done|done|explain|short mode|show tree|hide edit button|hide backlink|limit \d+|(due|scheduled|starts|happens|done) (today|tomorrow|before today|before tomorrow|on or before today|in (this|next|last) (week|month)|(before|after|on) \d{4}-\d{2}-\d{2})|(no|has) (due|scheduled|start|happens|done) date|(path|folder|filename|heading|description) (includes|does not include) .+|tags (include|do not include) #.+|priority is ((above|below|not) )?(lowest|low|none|medium|high|highest)|sort by [\w.]+( reverse)?|group by \w+( reverse)?|\(.+\)( OR \(.+\))+)$/;
for (const k of Object.keys(api.presets)) {
  for (const line of api.build(api.presets[k].state).lines) assert.match(line, ALLOWED, k + ': ' + line);
}
'''

DUMP = r'''
const fs = require('node:fs');
const vm = require('node:vm');
const source = /<script>([\s\S]*)<\/script>/.exec(fs.readFileSync(process.argv[1], 'utf8'))[1];
const window = {};
vm.runInNewContext(source, {window, document: {getElementById() { return null; }}});
const out = {shortest: window.voxTasks.build(window.voxTasks.shortest).output};
for (const k of Object.keys(window.voxTasks.presets)) out[k] = window.voxTasks.build(window.voxTasks.presets[k].state).output;
process.stdout.write(JSON.stringify(out));
'''


@unittest.skipUnless(shutil.which('node'), 'Node is required for website JavaScript tests')
class TasksQueryBuilderTests(unittest.TestCase):
    def test_builder_logic(self):
        result = subprocess.run(['node','-e',HARNESS,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)

    def test_static_examples_match_presets(self):
        import json
        result = subprocess.run(['node','-e',DUMP,str(GUIDE)],text=True,capture_output=True,timeout=30)
        self.assertEqual(result.returncode,0,result.stderr)
        presets = json.loads(result.stdout)
        html = GUIDE.read_text()
        for key,pid in (('shortest','default-query'),('today','example-today'),('overdue','example-overdue'),('week','example-week'),('inbox','example-inbox'),('daily','example-daily'),('nodue','example-nodue'),('priority','example-priority'),('done','example-done'),('or','example-or'),('voice','example-voice')):
            block = re.search(r'<pre class="guide-code" id="%s"><code>(.*?)</code>'%pid,html,re.S).group(1)
            self.assertEqual(unescape(block).rstrip('\n'),presets[key],key)

    def test_page_makes_no_network_requests(self):
        script = re.search(r'<script>(.*)</script>',GUIDE.read_text(),re.S).group(1)
        for needle in ('fetch(','XMLHttpRequest','sendBeacon','WebSocket','http://','https://','localStorage'):
            self.assertNotIn(needle,script)

    def test_every_docs_link_is_an_official_tasks_page(self):
        html = GUIDE.read_text()
        for url in re.findall(r'href="(https://publish\.obsidian\.md/tasks/[^"]+)"',html):
            self.assertRegex(url,r'^https://publish\.obsidian\.md/tasks/(Queries/(About\+Queries|Filters|Sorting|Grouping|Layout|Combining\+Filters|Explaining\+Queries|Limiting)|Getting\+Started/Dates)$')


if __name__ == '__main__':
    unittest.main()
