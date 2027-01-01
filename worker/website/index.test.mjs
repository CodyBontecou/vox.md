import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createWebsiteHandler, prefersMarkdown } from './index.mjs';

const data = { product: { name: 'Vox.md', url: 'https://vox.isolated.tech/' }, documents: [{ title: 'Guide', url: 'https://vox.isolated.tech/docs/' }] };
const fetch = createWebsiteHandler({ '/': '/index.md', '/docs/': '/docs/index.md' }, data);
const env = { ASSETS: { async fetch(request) {
  const path = new URL(request.url).pathname;
  if (path === '/index.md' || path === '/docs/index.md') return new Response('# Vox.md\n\nLocal capture for Markdown.', { headers: { 'Content-Type': 'text/plain', Vary: 'Accept-Encoding' } });
  if (path === '/') return new Response('<main><h1>Vox.md</h1></main>', { headers: { 'Content-Type': 'text/html', Vary: 'Accept-Encoding' } });
  if (path === '/app-icon.webp') return new Response(new Uint8Array([1, 2, 3]), { headers: { 'Content-Type': 'image/webp' } });
  return new Response('<h1>Page not found</h1><a href="/docs/">Documentation</a>', { status: 404, headers: { 'Content-Type': 'text/html' } });
} } };
const request = (path, accept = '*/*', method = 'GET') => new Request('https://vox.isolated.tech' + path, { method, headers: { Accept: accept } });

test('serves Android assetlinks.json', async () => {
  const response = await fetch(request('/.well-known/assetlinks.json'), env);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('Content-Type'), 'application/json');
  assert.equal(response.redirected, false);
  const [statement] = await response.json();
  assert.deepEqual(statement.relation, ['delegate_permission/common.handle_all_urls']);
  assert.equal(statement.target.package_name, 'md.vox.android');
  assert.deepEqual(statement.target.sha256_cert_fingerprints, ['05:31:F3:C3:C5:22:4F:9D:43:D7:05:39:F5:8E:74:B9:AD:E6:E0:A1:4F:D1:3A:D6:72:78:AD:11:AB:71:1E:5E']);
});

test('negotiates explicit Markdown and honors media quality', () => {
  assert.equal(prefersMarkdown('text/markdown'), true);
  assert.equal(prefersMarkdown('text/html;q=0.5, text/markdown;q=1'), true);
  for (const accept of ['*/*', 'text/html', 'text/markdown;q=0', 'text/markdown;q=2', 'text/html;q=1,text/markdown;q=0.5']) assert.equal(prefersMarkdown(accept), false, accept);
});

test('serves main content as Markdown for homepage and nested docs', async () => {
  for (const path of ['/', '/docs/']) {
    const response = await fetch(request(path, 'text/markdown'), env);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('Content-Type'), /^text\/markdown/);
    assert.equal(response.headers.get('Vary'), 'Accept-Encoding, Accept');
    assert.match(await response.text(), /^# Vox.md/);
  }
});

test('HTML stays HTML and binary assets stay binary', async () => {
  const html = await fetch(request('/', 'text/html'), env);
  assert.match(html.headers.get('Content-Type'), /text\/html/);
  assert.match(await html.text(), /<h1>/);
  const image = await fetch(request('/app-icon.webp'), env);
  assert.equal(image.headers.get('Content-Type'), 'image/webp');
  assert.equal((await image.arrayBuffer()).byteLength, 3);
});

test('missing documents return actual 404 and Markdown recovery links', async () => {
  for (const accept of ['text/html', 'text/markdown']) {
    const response = await fetch(request('/missing-page', accept), env);
    assert.equal(response.status, 404);
    assert.match(response.headers.get('Content-Type'), new RegExp(accept));
    assert.match(await response.text(), /docs/);
  }
});

test('missing API URLs and JSON requests return structured 404 errors', async () => {
  for (const [path, accept] of [['/api/capture', '*/*'], ['/missing', 'application/json']]) {
    const response = await fetch(request(path, accept), env);
    assert.equal(response.status, 404);
    assert.match(response.headers.get('Content-Type'), /application\/problem\+json/);
    assert.match((await response.json()).resolution, /no public capture API/);
  }
});

test('HEAD and unsupported methods preserve HTTP semantics', async () => {
  for (const path of ['/', '/missing', '/api/missing']) {
    const response = await fetch(request(path, 'text/markdown', 'HEAD'), env);
    assert.equal(await response.text(), '');
  }
  const response = await fetch(request('/', '*/*', 'POST'), env);
  assert.equal(response.status, 405);
  assert.equal(response.headers.get('Allow'), 'GET, HEAD');
  assert.equal((await response.json()).code, 'method_not_allowed');
});

 test('public information API returns product facts and document links without credentials', async () => {
  for (const [path, expected] of [['/api/v1/product', data.product], ['/api/v1/documents', { documents: data.documents }]]) {
    const response = await fetch(request(path), env);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('Access-Control-Allow-Origin'), '*');
    assert.deepEqual(await response.json(), expected);
    const head = await fetch(request(path, '*/*', 'HEAD'), env);
    assert.equal(head.status, 200);
    assert.equal(await head.text(), '');
  }
});

 test('Pages aliases exclude generated APIs and negotiated responses from indexing', async () => {
  for (const path of ['/', '/docs/', '/api/v1/product', '/api/v1/documents', '/missing']) {
    for (const accept of ['text/html', 'text/markdown']) {
      const preview = await fetch(new Request('https://codex-scheduler-preview.voxboard.pages.dev' + path, { headers: { Accept: accept } }), env);
      assert.equal(preview.headers.get('X-Robots-Tag'), 'noindex');
      const production = await fetch(request(path, accept), env);
      assert.equal(production.headers.get('X-Robots-Tag'), null);
    }
  }
});

test('serves the Apple app site association for shared Route links', async () => {
  for (const path of ['/.well-known/apple-app-site-association', '/apple-app-site-association']) {
    const response = await fetch(request(path), env);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('Content-Type'), 'application/json');
    assert.equal(response.redirected, false);
    const body = await response.json();
    const [detail] = body.applinks.details;
    assert.deepEqual(detail.appIDs, ['67KC823C9A.bontecou.Voxboard']);
    assert.deepEqual(detail.components.map(component => component['/']), ['/r', '/r/']);
  }
});

test('/r is a static Route page that reads its payload only from the fragment', async () => {
  for (const path of ['/r', '/r/']) {
    const response = await fetch(request(path, 'text/html'), env);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('Content-Type'), /^text\/html/);
    assert.equal(response.headers.get('Referrer-Policy'), 'no-referrer');
    assert.equal(response.headers.get('X-Robots-Tag'), 'noindex');
    assert.match(response.headers.get('Content-Security-Policy'), /default-src 'none'/);
    const html = await response.text();
    assert.match(html, /Open in Vox\.md/);
    assert.match(html, /Get Vox\.md/);
    assert.match(html, /https:\/\/apps\.apple\.com\/app\/id6758967337/);
    assert.match(html, /voxboard:\/\/route-import\?d=/);
    assert.match(html, /Redeem free access/);
    assert.match(html, /apps\.apple\.com\/redeem\?ctx=offercodes&id=/);
    assert.match(html, /location\.hash/);
    // Nothing on the page sends the fragment anywhere.
    assert.doesNotMatch(html, /fetch\(|XMLHttpRequest|sendBeacon|<script src=/);
  }
  const markdown = await fetch(request('/r', 'text/markdown'), env);
  assert.match(markdown.headers.get('Content-Type'), /^text\/html/);
});

test('the Route page script decodes a payload and only shows Redeem with a code', async () => {
  const { routeLinkPage } = await import('./index.mjs');
  const script = routeLinkPage.match(/<script>([\s\S]*)<\/script>/)[1];
  const route = {
    schemaVersion: 1, originID: 'custom-1', folderHint: 'Team Notes',
    route: { name: 'Standup', captureProcessingEnabled: true, postProcessingMode: 'meetingNotes' },
    destination: { noteTarget: { kind: 'rollingNote', pathTemplate: 'Standups/{period}.md', period: 'daily' }, placement: { kind: 'append' } },
  };
  const payload = Buffer.from(JSON.stringify(route)).toString('base64url');
  const run = hash => {
    const elements = new Map();
    const element = id => {
      if (!elements.has(id)) elements.set(id, { id, hidden: true, textContent: '', href: '#' });
      return elements.get(id);
    };
    const document = { title: '', getElementById: element };
    new Function('location', 'document', 'atob', 'TextDecoder', script)({ hash }, document, atob, TextDecoder);
    return { element, document };
  };
  const withoutCode = run('#' + payload);
  assert.equal(withoutCode.element('name').textContent, 'Standup');
  assert.equal(withoutCode.element('folder').textContent, 'Team Notes');
  assert.equal(withoutCode.element('open').href, 'voxboard://route-import?d=' + payload);
  assert.equal(withoutCode.element('redeem-block').hidden, true);
  assert.equal(withoutCode.element('route').hidden, false);

  const withCode = run('#' + payload + '&code=ABC123');
  assert.equal(withCode.element('redeem-block').hidden, false);
  assert.equal(withCode.element('code').textContent, 'ABC123');
  assert.equal(withCode.element('redeem').href, 'https://apps.apple.com/redeem?ctx=offercodes&id=6758967337&code=ABC123');

  const unsafeCode = run('#' + payload + '&code=%3Cscript%3E');
  assert.equal(unsafeCode.element('redeem-block').hidden, true);

  const broken = run('#not*base64');
  assert.equal(broken.element('error').hidden, false);
  assert.equal(broken.element('route').hidden, true);
});
