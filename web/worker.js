const REPO = 'narotechindia-code/LocoShare';

const SECURITY_HEADERS = {
  'Content-Security-Policy':
    "default-src 'self'; img-src 'self' data:; style-src 'self'; font-src 'self'; script-src 'none'; script-src-attr 'unsafe-inline'; object-src 'none'; base-uri 'self'; frame-ancestors 'none'; form-action 'self'; upgrade-insecure-requests",
  'Strict-Transport-Security': 'max-age=31536000; includeSubDomains; preload',
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=(), payment=()',
};

function escHtml(s) {
  return String(s || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function renderInlineMarkdown(text) {
  return escHtml(text)
    .replace(/`([^`]+)`/g, '<code>$1</code>')
    .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
}

function renderReleaseNotes(markdown) {
  if (!markdown || !String(markdown).trim()) return '';
  const lines = String(markdown).replace(/\r\n/g, '\n').split('\n');
  const out = [];
  let inList = false;

  const closeList = () => {
    if (inList) {
      out.push('</ul>');
      inList = false;
    }
  };

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) {
      closeList();
      continue;
    }
    if (line.startsWith('### ')) {
      closeList();
      out.push(`<h4>${renderInlineMarkdown(line.slice(4))}</h4>`);
    } else if (line.startsWith('## ')) {
      closeList();
      out.push(`<h3>${renderInlineMarkdown(line.slice(3))}</h3>`);
    } else if (line.startsWith('# ')) {
      // Skip duplicate top-level release title if it matches card title
      continue;
    } else if (line.startsWith('- ') || line.startsWith('* ')) {
      if (!inList) {
        out.push('<ul>');
        inList = true;
      }
      out.push(`<li>${renderInlineMarkdown(line.slice(2))}</li>`);
    } else {
      closeList();
      out.push(`<p>${renderInlineMarkdown(line)}</p>`);
    }
  }
  closeList();
  return out.join('');
}

function formatSize(bytes) {
  if (!bytes || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

async function fetchReleases() {
  try {
    const res = await fetch(`https://api.github.com/repos/${REPO}/releases`, {
      headers: {
        Accept: 'application/vnd.github+json',
        'User-Agent': 'Narotech-LocoShare-Worker',
      },
      cf: { cacheTtl: 60, cacheEverything: true },
    });
    if (!res.ok) return [];
    const data = await res.json();
    return Array.isArray(data) ? data : [];
  } catch {
    return [];
  }
}

const ASSET_NAME_RE = /^LocoShare-[0-9A-Za-z._-]+\.(apk|aab|exe|zip)$/;
const TAG_RE = /^v?[0-9A-Za-z._-]+$/;

function contentTypeForAsset(name) {
  const lower = name.toLowerCase();
  if (lower.endsWith('.apk')) return 'application/vnd.android.package-archive';
  if (lower.endsWith('.zip')) return 'application/zip';
  return 'application/octet-stream';
}

function assetLabel(name) {
  const lower = name.toLowerCase();
  if (lower.endsWith('.apk')) return 'Android APK (Install on Phone)';
  if (lower.endsWith('.aab')) return 'Google Play Bundle (.aab)';
  if (lower.endsWith('.exe')) return 'Windows Installer (.exe)';
  if (lower.endsWith('.zip')) return 'Windows Portable (.zip)';
  return '';
}

function proxyAssetUrl(tag, name) {
  return `/download/${encodeURIComponent(tag)}/${encodeURIComponent(name)}`;
}

async function handleAssetDownload(request, tag, name) {
  if (!TAG_RE.test(tag) || !ASSET_NAME_RE.test(name)) {
    return new Response('Not Found', { status: 404 });
  }
  const upstreamUrl = `https://github.com/${REPO}/releases/download/${encodeURIComponent(tag)}/${encodeURIComponent(name)}`;
  const reqHeaders = new Headers({
    'User-Agent': 'Narotech-LocoShare-Worker',
    Accept: '*/*',
  });
  const range = request.headers.get('range');
  if (range) reqHeaders.set('Range', range);
  const ifRange = request.headers.get('if-range');
  if (ifRange) reqHeaders.set('If-Range', ifRange);

  const upstream = await fetch(upstreamUrl, {
    method: request.method === 'HEAD' ? 'HEAD' : 'GET',
    headers: reqHeaders,
    redirect: 'follow',
  });

  if (!upstream.ok && upstream.status !== 206) {
    return new Response('Release asset unavailable', {
      status: upstream.status === 404 ? 404 : 502,
      headers: { 'Content-Type': 'text/plain; charset=utf-8' },
    });
  }

  const headers = new Headers();
  headers.set('Content-Type', contentTypeForAsset(name));
  headers.set('Content-Disposition', `attachment; filename="${name}"`);
  headers.set('Accept-Ranges', 'bytes');
  headers.set('X-Content-Type-Options', 'nosniff');
  headers.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains; preload');
  headers.set('Cache-Control', 'public, max-age=3600');
  for (const h of ['content-length', 'content-range', 'etag', 'last-modified']) {
    const val = upstream.headers.get(h);
    if (val) headers.set(h, val);
  }

  return new Response(request.method === 'HEAD' ? null : upstream.body, {
    status: upstream.status,
    headers,
  });
}

function withSecurityHeaders(res, statusOverride) {
  const headers = new Headers(res.headers);
  headers.delete('Server');
  headers.delete('X-Powered-By');
  for (const [k, v] of Object.entries(SECURITY_HEADERS)) {
    headers.set(k, v);
  }
  return new Response(res.body, {
    status: statusOverride || res.status,
    statusText: res.statusText,
    headers,
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    // Same-origin resumable streaming download proxy for mobile & desktop browsers
    const dlMatch = path.match(/^\/download\/([^/]+)\/([^/]+)$/);
    if (dlMatch && (request.method === 'GET' || request.method === 'HEAD')) {
      let tag;
      let name;
      try {
        tag = decodeURIComponent(dlMatch[1]);
        name = decodeURIComponent(dlMatch[2]);
      } catch {
        return new Response('Bad Request', { status: 400 });
      }
      return handleAssetDownload(request, tag, name);
    }

    let assetRes = await env.ASSETS.fetch(request);
    if (assetRes.status === 404) {
      const notFoundReq = new Request(new URL('/404.html', url.origin), request);
      const nf = await env.ASSETS.fetch(notFoundReq);
      return withSecurityHeaders(nf, 404);
    }

    const ct = assetRes.headers.get('content-type') || '';
    if (!ct.includes('text/html')) {
      return withSecurityHeaders(assetRes);
    }

    let html = await assetRes.text();
    const releases = await fetchReleases();

    if (releases.length > 0 && (path === '/' || path === '/index.html')) {
      const findLatestAsset = (predicate) => {
        for (const rel of releases) {
          const found = (rel.assets || []).find(predicate);
          if (found) return { tag: rel.tag_name || '', asset: found };
        }
        return null;
      };
      const winExeHit = findLatestAsset((a) => a.name.toLowerCase().endsWith('.exe'));
      const winZipHit = findLatestAsset((a) => a.name.toLowerCase().endsWith('.zip'));
      const apkHit = findLatestAsset((a) => a.name.toLowerCase().endsWith('.apk'));

      if (winExeHit) {
        const { tag, asset: winExe } = winExeHit;
        const href = tag ? proxyAssetUrl(tag, winExe.name) : escHtml(winExe.browser_download_url);
        html = html.replaceAll(
          'https://github.com/narotechindia-code/LocoShare/releases/latest/download/LocoShare-Setup-x64.exe',
          `${href}" download="${escHtml(winExe.name)}`
        );
        html = html.replaceAll(
          '<span data-size="win-exe">Installer</span>',
          `<span data-size="win-exe">${escHtml(formatSize(winExe.size))}</span>`
        );
      }
      if (winZipHit) {
        const { tag, asset: winZip } = winZipHit;
        const href = tag ? proxyAssetUrl(tag, winZip.name) : escHtml(winZip.browser_download_url);
        html = html.replaceAll(
          'https://github.com/narotechindia-code/LocoShare/releases/latest/download/LocoShare-Portable-x64.zip',
          `${href}" download="${escHtml(winZip.name)}`
        );
        html = html.replaceAll(
          '<span data-size="win-zip">x64</span>',
          `<span data-size="win-zip">${escHtml(formatSize(winZip.size))}</span>`
        );
      }
      if (apkHit) {
        const { tag, asset: apk } = apkHit;
        const href = tag ? proxyAssetUrl(tag, apk.name) : escHtml(apk.browser_download_url);
        html = html.replaceAll(
          'https://github.com/narotechindia-code/LocoShare/releases/latest/download/LocoShare-Android-Release.apk',
          `${href}" download="${escHtml(apk.name)}`
        );
        html = html.replaceAll(
          '<span data-size="android-apk">APK</span>',
          `<span data-size="android-apk">${escHtml(formatSize(apk.size))}</span>`
        );
      }
    } else if (releases.length > 0 && (path === '/releases' || path === '/releases.html')) {
      const orderRank = (n) => {
        const l = n.toLowerCase();
        if (l.endsWith('.apk')) return 0;
        if (l.endsWith('.exe')) return 1;
        if (l.endsWith('.zip')) return 2;
        if (l.endsWith('.aab')) return 3;
        return 4;
      };
      const cards = releases
        .map((rel, idx) => {
          const tag = rel.tag_name || '';
          const sortedAssets = [...(rel.assets || [])].sort(
            (a, b) => orderRank(a.name) - orderRank(b.name)
          );
          const assets = sortedAssets
            .map((a) => {
              const href = tag && ASSET_NAME_RE.test(a.name)
                ? proxyAssetUrl(tag, a.name)
                : escHtml(a.browser_download_url);
              const label = assetLabel(a.name);
              const meta = [label, formatSize(a.size)].filter(Boolean).join(' • ');
              return `
              <a href="${href}" download="${escHtml(a.name)}" class="release-asset-btn">
                <span class="asset-name">${escHtml(a.name)}</span>
                <span class="asset-meta">${escHtml(meta)}</span>
              </a>`;
            })
            .join('');
          const date = rel.published_at
            ? new Date(rel.published_at).toLocaleDateString('en-US', {
                year: 'numeric',
                month: 'short',
                day: 'numeric',
              })
            : '';
          const notesHtml = renderReleaseNotes(rel.body);
          return `
            <article class="release-card">
              <div class="release-head">
                <div class="release-title-row">
                  <span class="release-tag">${idx === 0 ? 'Latest' : 'Release'}</span>
                  ${idx === 0 ? '<span class="release-latest">Official</span>' : ''}
                </div>
                <span class="release-date">${escHtml(date)}</span>
              </div>
              <h2 class="release-name">${escHtml(rel.name || 'LocoShare Release')}</h2>
              ${notesHtml ? `<div class="release-notes">${notesHtml}</div>` : ''}
              <div class="release-assets">${assets}</div>
            </article>`;
        })
        .join('');

      html = html.replace(/<!--SSR_RELEASES-->[\s\S]*<!--\/SSR_RELEASES-->/, cards);
    }

    const res = new Response(html, { status: 200, headers: assetRes.headers });
    return withSecurityHeaders(res);
  },
};
