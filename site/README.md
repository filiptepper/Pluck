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

- `site/assets/screenshots/hero-main.png` (currently `1600×1000`) — Main window with Line 6 Helix Native and sidebar
- `site/assets/screenshots/audio-controls.png` (currently `1200×900`) — Audio routing, buffer size, latency readout, and VU meters
- `site/assets/screenshots/midi-setup.png` (currently `1200×900`) — MIDI sources, Bluetooth MIDI pairing, and MIDI Monitor

## Configure Custom Domain & Donate Link

Once your domain is connected to Cloudflare Pages, replace `YOUR-DOMAIN.com` in:

- `site/index.html` (canonical, Open Graph, and Twitter Card URLs)
- `site/robots.txt`
- `site/sitemap.xml`

Replace `YOUR-DONATE-URL` in `site/index.html` (top nav and donate banner) with your donation link (for example, GitHub Sponsors or Ko-fi).

## Local Preview

```bash
python3 -m http.server 8000 -d site
```

Open <http://localhost:8000>.
