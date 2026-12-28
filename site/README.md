# Pluck Website (`site/`)

Static landing page for **Pluck** — zero build step, zero npm dependencies, deployed with Cloudflare Pages.

## Cloudflare Pages Setup

In the Cloudflare dashboard (**Workers & Pages → Create → Pages → Connect to Git**):

- **Production branch:** `main`
- **Framework preset:** None
- **Build command:** *(leave empty)*
- **Build output directory:** `site`
- **Build watch paths:** `site/*`

Pull requests touching `site/` automatically get preview URLs. macOS CI (`.github/workflows/ci.yml`) ignores changes inside `site/**`.

## Replace Placeholder Screenshots

Drop real PNG screenshots into `site/assets/screenshots/` using the same filenames (or update `width`/`height` in `index.html` if aspect ratios change):

- `site/assets/screenshots/hero-main.webp` (currently `1920×976`) — Main window with Line 6 Helix Native and sidebar
- `site/assets/screenshots/audio-controls.webp` (currently `512×748`) — Audio routing, buffer size, latency readout, and VU meters
- `site/assets/screenshots/midi-setup.webp` (currently `1120×646`) — MIDI sources, Bluetooth MIDI pairing, and MIDI Monitor

## Custom Domain

Canonical URLs, Open Graph metadata, `robots.txt`, and `sitemap.xml` are configured for `https://getpluckapp.com`.

## Local Preview

```bash
python3 -m http.server 8000 -d site
```

Open <http://localhost:8000>.
