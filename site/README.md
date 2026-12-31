# heyvedu.com

The website: a static [Astro](https://astro.build) site, served by a Cloudflare Worker with static files only.

```bash
npm ci
npm run dev        # http://localhost:4321
npm run build
npm run seo        # checks titles, descriptions, links, sitemap and structured data in dist/
npm run og         # remakes the social image from scripts/og-image.html (needs Google Chrome)
```

Needs Node 24 (`.node-version`). To add a page, create `src/pages/<name>.astro`; the sitemap picks it up.

## Deploying

Every push to `main` that touches `site/` is built and published by Cloudflare Workers Builds. If the
build or `npm run seo` fails, the live site stays as it was. To undo a release, open the Worker's
**Deployments** in the Cloudflare dashboard and roll back.

These settings are in the Cloudflare dashboard, under **Workers & Pages → heyvedu-site → Settings → Builds**:

| Setting | Value |
| --- | --- |
| Repository | `rajan9519/heyvedu` |
| Project name | `heyvedu-site` (must match `wrangler.jsonc`) |
| GitHub access | The Cloudflare Workers and Pages app must be allowed to see this repository |
| Production branch | `main`, with preview builds turned off |
| Root directory | `site` |
| Build command | `npm run build && npm run seo` |
| Deploy command | `npx wrangler deploy` |
| Build watch paths | `site/*` |

`wrangler.jsonc` sends `heyvedu.com/*` to the Worker. `app.heyvedu.com` (downloads and updates) is separate
and not affected. A redirect rule on the domain sends `www.heyvedu.com` to `heyvedu.com`. Behind the Worker, the old server still has a copy from 31 December 2026
(`deploy/heyvedu.nginx`): removing the route brings that copy back.
