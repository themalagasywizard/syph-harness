# Syph website

A static, single-page marketing site for Syph. No build step and no dependencies beyond Google Fonts.

- `index.html` holds the page, its styles and scripts.
- `assets/logo.js` is the Syph mark from the Genesis film. The hero redraws it live (grows from a seed, swims, follows the cursor) and the open-source section tiles it into a field.
- `assets/genesis.mp4` is the Genesis film re-encoded at 1280×720 for the web (about 5 MB).
- `assets/*.webp` are screenshots of the desktop app.

Preview locally:

```bash
cd website && python3 -m http.server 8000
# open http://localhost:8000
```

Deploy by serving the `website/` folder from any static host (GitHub Pages, Netlify, Vercel, Cloudflare Pages).
