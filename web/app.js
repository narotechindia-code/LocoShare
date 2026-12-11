const REPO = 'narotechindia-code/LocoShare';
const LATEST_API = `https://api.github.com/repos/${REPO}/releases/latest`;
const ALL_RELEASES_API = `https://api.github.com/repos/${REPO}/releases`;

function formatSize(bytes) {
  if (!bytes || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function formatDate(iso) {
  if (!iso) return '';
  return new Date(iso).toLocaleDateString(undefined, {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
  });
}

function findAsset(assets, matcher) {
  return (assets || []).find((a) => matcher(a.name.toLowerCase()));
}

async function hydrateLatestRelease() {
  try {
    const res = await fetch(LATEST_API, { headers: { Accept: 'application/vnd.github+json' } });
    if (!res.ok) return;
    const release = await res.json();
    const tag = release.tag_name || 'v1.0.0';
    const assets = release.assets || [];

    const winExe = findAsset(assets, (n) => n.endsWith('.exe'));
    const winZip = findAsset(assets, (n) => n.endsWith('.zip'));
    const androidApk = findAsset(assets, (n) => n.endsWith('.apk'));

    document.querySelectorAll('[data-version-badge]').forEach((el) => {
      el.textContent = tag;
    });

    if (winExe) {
      document.querySelectorAll('[data-dl="win-exe"]').forEach((el) => {
        el.href = winExe.browser_download_url;
      });
      document.querySelectorAll('[data-size="win-exe"]').forEach((el) => {
        el.textContent = formatSize(winExe.size);
      });
    }

    if (winZip) {
      document.querySelectorAll('[data-dl="win-zip"]').forEach((el) => {
        el.href = winZip.browser_download_url;
      });
      document.querySelectorAll('[data-size="win-zip"]').forEach((el) => {
        el.textContent = formatSize(winZip.size);
      });
    }

    if (androidApk) {
      document.querySelectorAll('[data-dl="android-apk"]').forEach((el) => {
        el.href = androidApk.browser_download_url;
      });
      document.querySelectorAll('[data-size="android-apk"]').forEach((el) => {
        el.textContent = formatSize(androidApk.size);
      });
    }
  } catch (_) {
    // Keep fallback v1.0.0 URLs on network/rate-limit error
  }
}

async function renderReleasesPage() {
  const container = document.getElementById('releases-list');
  if (!container) return;

  try {
    const res = await fetch(ALL_RELEASES_API, { headers: { Accept: 'application/vnd.github+json' } });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const releases = await res.json();

    if (!Array.isArray(releases) || releases.length === 0) {
      container.innerHTML = '<div class="release-empty">No releases published yet.</div>';
      return;
    }

    container.innerHTML = releases
      .map((rel, idx) => {
        const assets = rel.assets || [];
        const assetButtons = assets
          .map(
            (a) => `
            <a href="${a.browser_download_url}" class="release-asset-btn">
              <span class="asset-name">${a.name}</span>
              <span class="asset-meta">${formatSize(a.size)} • ${a.download_count} downloads</span>
            </a>`
          )
          .join('');

        return `
          <article class="release-card">
            <div class="release-head">
              <div class="release-title-row">
                <span class="release-tag">${rel.tag_name}</span>
                ${idx === 0 ? '<span class="release-latest">Latest</span>' : ''}
              </div>
              <span class="release-date">${formatDate(rel.published_at)}</span>
            </div>
            <h2 class="release-name">${rel.name || rel.tag_name}</h2>
            ${rel.body ? `<p class="release-notes">${rel.body.replace(/</g, '&lt;')}</p>` : ''}
            <div class="release-assets">${assetButtons}</div>
          </article>
        `;
      })
      .join('');
  } catch (err) {
    container.innerHTML = `
      <div class="release-empty">
        Unable to load releases right now.
        <a href="https://github.com/${REPO}/releases" target="_blank" rel="noopener">View on GitHub</a>
      </div>`;
  }
}

document.addEventListener('DOMContentLoaded', () => {
  hydrateLatestRelease();
  renderReleasesPage();

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
        }
      });
    },
    { threshold: 0.12 }
  );
  document.querySelectorAll('.reveal').forEach((el) => observer.observe(el));
});

window.addEventListener(
  'scroll',
  () => {
    const y = window.scrollY;
    document.querySelectorAll('.float-card').forEach((card, i) => {
      const dir = i % 2 === 0 ? -1 : 1;
      card.style.setProperty('--scroll-y', `${Math.min(y * 0.08 * dir, 24)}px`);
    });
  },
  { passive: true }
);
