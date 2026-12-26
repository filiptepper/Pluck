'use strict';

(() => {
  const RELEASE_API_URL = 'https://api.github.com/repos/filiptepper/Pluck/releases/latest';
  const REQUEST_TIMEOUT_MS = 5000;

  async function hydrateLatestRelease() {
    const downloadLinks = document.querySelectorAll('[data-download-link]');
    const versionBadges = document.querySelectorAll('[data-release-version]');
    if (!downloadLinks.length && !versionBadges.length) {
      return;
    }

    const controller = new AbortController();
    const timerId = window.setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);

    try {
      const response = await fetch(RELEASE_API_URL, {
        headers: { Accept: 'application/vnd.github+json' },
        signal: controller.signal,
      });

      if (!response.ok) {
        return;
      }

      const release = await response.json();
      const assets = Array.isArray(release.assets) ? release.assets : [];
      const dmgAsset = assets.find(
        (asset) =>
          asset &&
          typeof asset.name === 'string' &&
          asset.name.toLowerCase().endsWith('.dmg') &&
          typeof asset.browser_download_url === 'string' &&
          asset.browser_download_url.startsWith('https://github.com/filiptepper/Pluck/releases/')
      );

      if (!dmgAsset) {
        return;
      }

      downloadLinks.forEach((link) => {
        link.setAttribute('href', dmgAsset.browser_download_url);
      });

      if (typeof release.tag_name === 'string' && release.tag_name.trim() !== '') {
        const tag = release.tag_name.trim();
        versionBadges.forEach((badge) => {
          badge.textContent = badge.classList.contains('inline-version') ? `(${tag})` : tag;
          badge.hidden = false;
        });
      }
    } catch {
      // Fail silently and preserve static /releases/latest fallback links.
    } finally {
      window.clearTimeout(timerId);
    }
  }

  function setupLightbox() {
    const dialog = document.getElementById('lightbox');
    const image = document.getElementById('lightbox-img');
    const caption = document.getElementById('lightbox-caption');
    const closeButton = dialog ? dialog.querySelector('.lightbox-close') : null;
    const triggers = document.querySelectorAll('[data-lightbox-src]');

    if (!dialog || !image || !caption || !closeButton || !triggers.length) {
      return;
    }

    if (typeof dialog.showModal !== 'function') {
      return;
    }

    let lastTrigger = null;

    triggers.forEach((trigger) => {
      trigger.addEventListener('click', () => {
        const src = trigger.getAttribute('data-lightbox-src');
        const text = trigger.getAttribute('data-lightbox-caption') || '';
        const thumb = trigger.querySelector('img');

        if (!src) {
          return;
        }

        lastTrigger = trigger;
        image.setAttribute('src', src);
        image.setAttribute('alt', thumb ? thumb.getAttribute('alt') || text : text);
        caption.textContent = text;
        dialog.showModal();
        closeButton.focus();
      });
    });

    closeButton.addEventListener('click', () => {
      dialog.close();
    });

    dialog.addEventListener('click', (event) => {
      if (event.target === dialog) {
        dialog.close();
      }
    });

    dialog.addEventListener('close', () => {
      image.removeAttribute('src');
      if (lastTrigger && typeof lastTrigger.focus === 'function') {
        lastTrigger.focus();
      }
      lastTrigger = null;
    });
  }

  hydrateLatestRelease();
  setupLightbox();
})();
