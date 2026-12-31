import { SITE } from '../data/site';

// Every page is listed on its own, except the 404. scripts/seo-audit.mjs checks it against the build.
const pages = Object.keys(import.meta.glob('./**/*.astro'))
  .map((file) => file.replace(/^\.\//, '/').replace(/(index)?\.astro$/, ''))
  .filter((path) => path !== '/404')
  .map((path) => (path.endsWith('/') ? path : `${path}/`))
  .sort();

export const GET = () =>
  new Response(
    `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${pages
      .map((path) => `  <url><loc>${SITE}${path}</loc></url>`)
      .join('\n')}\n</urlset>\n`,
    { headers: { 'Content-Type': 'application/xml' } },
  );
