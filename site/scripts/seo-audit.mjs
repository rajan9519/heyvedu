// Checks the build in dist/ and fails if a page would hurt search results or has a broken link.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { parse } from 'node-html-parser';

const SITE = 'https://heyvedu.com', dist = new URL('../dist/', import.meta.url);
const problems = [], titles = new Map(), descriptions = new Map(), indexable = [];
const files = readdirSync(dist, { recursive: true }).filter((f) => f.endsWith('.html'));
const pages = new Map(files.map((f) => [`/${f.replace(/index\.html$/, '')}`, parse(readFileSync(new URL(f, dist), 'utf8'))]));

for (const [path, page] of pages) {
  const bad = (message) => problems.push(`${path}: ${message}`);
  const meta = (name) => page.querySelector(`meta[name="${name}"], meta[property="${name}"]`)?.getAttribute('content') ?? '';
  const noindex = meta('robots').includes('noindex');
  const title = page.querySelector('title')?.text ?? '', description = meta('description');
  if (page.querySelectorAll('h1').length !== 1) bad('needs exactly one h1');
  if (!page.querySelector('html')?.getAttribute('lang')) bad('has no language');
  if (!noindex) {
    indexable.push(`${SITE}${path}`);
    if (title.length < 25 || title.length > 60) bad(`title is ${title.length} characters, aim for 25 to 60`);
    if (description.length < 70 || description.length > 160) bad(`description is ${description.length} characters, aim for 70 to 160`);
    if (page.querySelector('link[rel="canonical"]')?.getAttribute('href') !== `${SITE}${path}`) bad('canonical link is wrong');
    for (const [seen, value, what] of [[titles, title, 'title'], [descriptions, description, 'description']]) {
      if (seen.has(value)) bad(`same ${what} as ${seen.get(value)}`);
      seen.set(value, path);
    }
  }
  if (!meta('og:image').startsWith(SITE) || !existsSync(new URL(`.${new URL(meta('og:image')).pathname}`, dist))) bad('social image is missing');
  for (const script of page.querySelectorAll('script[type="application/ld+json"]')) {
    try { JSON.parse(script.text); } catch { bad('structured data is not valid JSON'); }
  }
  for (const image of page.querySelectorAll('img')) if (image.getAttribute('alt') === undefined) bad(`image without alt: ${image.getAttribute('src')}`);
  for (const element of page.querySelectorAll('[href], [src]')) {
    const link = element.getAttribute('href') ?? element.getAttribute('src');
    if (/^(https?:|mailto:|data:)/.test(link)) continue;
    const url = new URL(link, `${SITE}${path}`), target = pages.get(url.pathname);
    if (!target && !(/\.\w+$/.test(url.pathname) && existsSync(new URL(`.${url.pathname}`, dist)))) bad(`broken link: ${link}`);
    else if (target && url.hash && !target.getElementById(url.hash.slice(1))) bad(`nothing on the page matches ${link}`);
  }
}
const listed = [...readFileSync(new URL('sitemap.xml', dist), 'utf8').matchAll(/<loc>(.*?)<\/loc>/g)].map((m) => m[1]);
if (listed.sort().join() !== indexable.sort().join()) problems.push(`sitemap.xml lists ${listed.join(', ')} but the pages are ${indexable.join(', ')}`);
if (!readFileSync(new URL('robots.txt', dist), 'utf8').includes(`Sitemap: ${SITE}/sitemap.xml`)) problems.push('robots.txt does not name the sitemap');

if (problems.length) { console.error(problems.join('\n')); process.exit(1); }
console.log(`${pages.size} pages checked, no problems.`);
