// The build fills this map from the site's actual HTML documents.
const markdownRoutes = /* @generated-markdown-routes */ {};
const publicData = /* @generated-public-data */ {};

export function prefersMarkdown(accept = '') {
  const types = accept.toLowerCase().split(',').map(part => {
    const [type, ...parameters] = part.trim().split(';');
    const quality = parameters.find(value => value.trim().startsWith('q='));
    const q = quality ? Number(quality.trim().slice(2)) : 1;
    return { type: type.trim(), q: Number.isFinite(q) && q >= 0 && q <= 1 ? q : 0 };
  });
  const markdown = types.find(value => value.type === 'text/markdown')?.q ?? 0;
  const html = types.find(value => value.type === 'text/html')?.q ?? 0;
  return markdown > 0 && markdown >= html;
}

function negotiated(response, request, contentType) {
  const headers = new Headers(response.headers);
  const vary = (headers.get('Vary') || '').split(',').map(value => value.trim()).filter(Boolean);
  if (!vary.some(value => value.toLowerCase() === 'accept')) vary.push('Accept');
  headers.set('Vary', vary.join(', '));
  if (contentType) headers.set('Content-Type', contentType);
  headers.set('X-Content-Type-Options', 'nosniff');
  // Pages aliases are duplicate hosts, including generated API responses.
  if (new URL(request.url).hostname.endsWith('.pages.dev')) {
    headers.set('X-Robots-Tag', 'noindex');
  }
  return new Response(request.method === 'HEAD' ? null : response.body, {
    status: response.status, statusText: response.statusText, headers,
  });
}

function problem(request, status, code, detail) {
  return negotiated(Response.json({
    type: 'about:blank', title: status === 404 ? 'Not Found' : 'Method Not Allowed',
    status, code, detail, instance: new URL(request.url).pathname,
    resolution: 'Read https://vox.isolated.tech/developers for public metadata endpoints, or https://vox.isolated.tech/docs/ for local app integrations. This website has no public capture API.',
  }, { status, headers: status === 405 ? { Allow: 'GET, HEAD' } : {} }), request, 'application/problem+json; charset=utf-8');
}

// Shared Route links (#300). The payload and any offer code live in the URL
// fragment, which browsers never send to this server; the page reads them
// client-side and nothing here logs or stores them.
export const APP_STORE_ID = '6758967337';
export const APP_ID = '67KC823C9A.bontecou.Voxboard';

export const appleAppSiteAssociation = {
  applinks: {
    details: [{
      appIDs: [APP_ID],
      components: [
        { '/': '/r', comment: 'Shared Route links' },
        { '/': '/r/', comment: 'Shared Route links' },
      ],
    }],
  },
};

// Android App Links (#682). Fingerprint is the Google Play app-signing key
// (Play Console > App integrity), not the upload key.
export const ANDROID_PACKAGE = 'md.vox.android';
export const ANDROID_PLAY_SIGNING_SHA256 = '05:31:F3:C3:C5:22:4F:9D:43:D7:05:39:F5:8E:74:B9:AD:E6:E0:A1:4F:D1:3A:D6:72:78:AD:11:AB:71:1E:5E';

export const androidAssetLinks = [{
  relation: ['delegate_permission/common.handle_all_urls'],
  target: {
    namespace: 'android_app',
    package_name: ANDROID_PACKAGE,
    sha256_cert_fingerprints: [ANDROID_PLAY_SIGNING_SHA256],
  },
}];

export const routeLinkPage = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<meta name="referrer" content="no-referrer">
<title>Add a Route · Vox.md</title>
<link rel="icon" href="/favicon.ico">
<style>
:root { color-scheme: light dark; --bg:#fafafa; --card:#fff; --text:#171717; --muted:#6b6b6b; --border:#e5e5e5; --accent:#0a0a0a; --on-accent:#fff; }
@media (prefers-color-scheme: dark) { :root { --bg:#0a0a0a; --card:#161616; --text:#ededed; --muted:#a1a1a1; --border:#2e2e2e; --accent:#ededed; --on-accent:#0a0a0a; } }
* { box-sizing: border-box; }
body { margin:0; background:var(--bg); color:var(--text); font: 17px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; }
main { max-width: 480px; margin: 0 auto; padding: max(24px, env(safe-area-inset-top)) 20px max(32px, env(safe-area-inset-bottom)); }
header { display:flex; align-items:center; gap:14px; margin: 8px 0 20px; }
header img { width:56px; height:56px; border-radius:13px; }
h1 { font-size: 26px; line-height:1.2; margin:0; letter-spacing:-0.02em; }
.eyebrow { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; text-transform:uppercase; letter-spacing:0.06em; color:var(--muted); margin:0 0 2px; }
.card { background:var(--card); border:1px solid var(--border); border-radius:16px; padding:16px; margin: 0 0 16px; }
dl { margin:0; } dt { font: 11px ui-monospace, SFMono-Regular, Menlo, monospace; text-transform:uppercase; letter-spacing:0.06em; color:var(--muted); }
dd { margin: 2px 0 12px; } dd:last-child { margin-bottom:0; }
.button { display:flex; align-items:center; justify-content:center; min-height:52px; border-radius:999px; font-weight:600; text-decoration:none; margin: 0 0 10px; border:1px solid var(--border); color:var(--text); background:var(--card); }
.button.primary { background:var(--accent); color:var(--on-accent); border-color:var(--accent); }
.step { color:var(--muted); font-size:15px; margin: 4px 0 18px; }
code { font: 15px ui-monospace, SFMono-Regular, Menlo, monospace; background:var(--card); border:1px solid var(--border); border-radius:8px; padding: 2px 6px; user-select: all; }
.error { color:#d93036; }
[hidden] { display:none !important; }
</style>
</head>
<body>
<main>
  <header>
    <img src="/app-icon.webp" alt="" width="56" height="56">
    <div><p class="eyebrow">Vox.md Route</p><h1 id="name">Add a Route</h1></div>
  </header>
  <p id="error" class="error" hidden>This link doesn't contain a Route. Ask the person who sent it for a new link.</p>
  <section id="route" hidden>
    <div class="card">
      <dl>
        <dt>Process</dt><dd id="process"></dd>
        <dt>Deliver</dt><dd id="deliver"></dd>
        <dt id="folder-label" hidden>Folder to pick</dt><dd id="folder" hidden></dd>
      </dl>
    </div>
    <p class="step" id="folder-step"></p>
    <a class="button primary" id="open" href="#">Open in Vox.md</a>
    <p class="step">Vox.md opens, asks you to add this Route, then to pick the folder.</p>
    <a class="button" id="get" href="https://apps.apple.com/app/id${APP_STORE_ID}">Get Vox.md</a>
    <p class="step">Don't have Vox.md yet? Install it, then come back to this page and tap <strong>Open in Vox.md</strong> again.</p>
    <div id="redeem-block" hidden>
      <a class="button" id="redeem" href="#">Redeem free access</a>
      <p class="step">Your access code: <code id="code"></code>. Redeeming it in the App Store unlocks Vox.md, so you can skip the plans screen. You can also enter it in Vox.md under <strong>Redeem code</strong>.</p>
    </div>
  </section>
</main>
<script>
(function () {
  var appStoreId = '${APP_STORE_ID}';
  var parts = location.hash.replace(/^#/, '').split('&');
  var payload = null, code = null;
  for (var i = 0; i < parts.length; i++) {
    var part = parts[i];
    if (part.indexOf('code=') === 0) code = decodeURIComponent(part.slice(5));
    else if (part.indexOf('d=') === 0) payload = part.slice(2);
    else if (part && part.indexOf('=') < 0 && payload === null) payload = part;
  }
  function show(id, text) { var el = document.getElementById(id); el.textContent = text; el.hidden = false; }
  function fail() { document.getElementById('error').hidden = false; }
  if (!payload || payload.length > 12000 || !/^[A-Za-z0-9_-]+$/.test(payload)) { fail(); return; }
  var route;
  try {
    var b64 = payload.replace(/-/g, '+').replace(/_/g, '/');
    while (b64.length % 4) b64 += '=';
    var bytes = Uint8Array.from(atob(b64), function (c) { return c.charCodeAt(0); });
    route = JSON.parse(new TextDecoder().decode(bytes));
  } catch (e) { fail(); return; }
  if (!route || route.schemaVersion !== 1 || !route.route) { fail(); return; }
  var name = String(route.route.name || '').trim() || 'Untitled Route';
  document.getElementById('name').textContent = name;
  document.title = name + ' · Vox.md Route';
  var modes = { none: 'Keep original', clean: 'Clean prose', todoList: 'Checklist', meetingNotes: 'Meeting summary', custom: 'Custom instruction' };
  show('process', route.route.captureProcessingEnabled ? (modes[route.route.postProcessingMode] || 'Processed') + ', on-device Apple Intelligence' : 'Kept as captured');
  var d = route.destination, deliver = 'You choose where it writes';
  if (d && d.noteTarget) {
    var periods = { daily: 'Daily note', weekly: 'Weekly note', monthly: 'Monthly note', quarterly: 'Quarterly note', yearly: 'Yearly note' };
    var t = d.noteTarget;
    var target = t.kind === 'rollingNote' ? (periods[t.period] || 'Rolling note') + ' (' + t.pathTemplate + ')'
      : t.kind === 'existingNote' ? String(t.relativePath) : 'New note (' + t.pathTemplate + ')';
    var p = d.placement || {};
    var where = p.kind === 'prepend' ? 'added at the top' : p.kind === 'beneathHeading' && p.selector ? 'under “' + p.selector.title + '”' : 'added at the bottom';
    deliver = target + ', ' + where;
  }
  show('deliver', deliver);
  var hint = String(route.folderHint || '').trim();
  if (hint) {
    document.getElementById('folder-label').hidden = false;
    show('folder', hint);
    document.getElementById('folder-step').textContent = 'In Vox.md, pick the “' + hint + '” folder. It may be under Shared in Files.';
  } else {
    document.getElementById('folder-step').textContent = 'In Vox.md, pick the folder this Route should write to.';
  }
  document.getElementById('open').href = 'voxboard://route-import?d=' + payload;
  if (code && /^[A-Za-z0-9]{1,64}$/.test(code)) {
    document.getElementById('code').textContent = code;
    document.getElementById('redeem').href = 'https://apps.apple.com/redeem?ctx=offercodes&id=' + appStoreId + '&code=' + encodeURIComponent(code);
    document.getElementById('redeem-block').hidden = false;
  }
  document.getElementById('route').hidden = false;
})();
</script>
</body>
</html>
`;

function routeLinkResponse(request, pathname) {
  if (pathname === '/.well-known/apple-app-site-association' || pathname === '/apple-app-site-association') {
    return negotiated(Response.json(appleAppSiteAssociation, { headers: {
      'Cache-Control': 'public, max-age=3600',
    } }), request, 'application/json');
  }
  if (pathname === '/.well-known/assetlinks.json') {
    return negotiated(Response.json(androidAssetLinks, { headers: {
      'Cache-Control': 'public, max-age=3600',
    } }), request, 'application/json');
  }
  if (pathname === '/r' || pathname === '/r/') {
    return negotiated(new Response(routeLinkPage, { headers: {
      'Cache-Control': 'public, max-age=300',
      'Referrer-Policy': 'no-referrer',
      'X-Robots-Tag': 'noindex',
      'Content-Security-Policy': "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    } }), request, 'text/html; charset=utf-8');
  }
  return null;
}

export function createWebsiteHandler(routes, data = {}) {
  return async function fetch(request, env) {
    const url = new URL(request.url);
    if (!['GET', 'HEAD'].includes(request.method)) {
      return problem(request, 405, 'method_not_allowed', 'This public website supports reading documents with GET or HEAD.');
    }
    if (url.pathname === '/api/v1/product' || url.pathname === '/api/v1/documents') {
      const body = url.pathname.endsWith('/product') ? data.product : { documents: data.documents };
      return negotiated(Response.json(body, { headers: {
        'Cache-Control': 'public, max-age=300', 'Access-Control-Allow-Origin': '*',
      } }), request);
    }
    const routeLink = routeLinkResponse(request, url.pathname);
    if (routeLink) return routeLink;
    const markdown = prefersMarkdown(request.headers.get('Accept') || '');
    const markdownPath = Object.hasOwn(routes, url.pathname) ? routes[url.pathname] : undefined;
    if (markdown && markdownPath) {
      const assetURL = new URL(markdownPath, url);
      const asset = await env.ASSETS.fetch(new Request(assetURL, request));
      return negotiated(asset, request, 'text/markdown; charset=utf-8');
    }
    const response = await env.ASSETS.fetch(request);
    if (response.status === 404) {
      if (markdown) {
        return negotiated(new Response('# Page not found\n\nThe requested Vox.md page does not exist. Start with the [homepage](https://vox.isolated.tech/), [documentation](https://vox.isolated.tech/docs/), [sitemap](https://vox.isolated.tech/sitemap.xml), or [agent guide](https://vox.isolated.tech/llms.txt).\n', { status: 404 }), request, 'text/markdown; charset=utf-8');
      }
      if (/^\/api(?:\/|$)/.test(url.pathname) || request.headers.get('Accept')?.includes('application/json')) {
        return problem(request, 404, 'resource_not_found', 'The requested resource does not exist. Vox.md is a local app for Apple devices and Android; this website publishes product information and documentation.');
      }
    }
    return negotiated(response, request);
  };
}

export default { fetch: createWebsiteHandler(markdownRoutes, publicData) };
