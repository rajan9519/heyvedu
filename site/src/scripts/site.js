// Mobile menu
const menuButton = document.querySelector('.menu-toggle');
const navLinks = document.querySelector('.nav-links');
menuButton?.addEventListener('click', () => {
  const open = menuButton.getAttribute('aria-expanded') !== 'true';
  menuButton.setAttribute('aria-expanded', String(open));
  menuButton.querySelector('.sr-only').textContent = open ? 'Close menu' : 'Open menu';
  navLinks.classList.toggle('open', open);
});
navLinks?.addEventListener('click', (event) => {
  if (!event.target.closest('a')) return;
  navLinks.classList.remove('open');
  menuButton.setAttribute('aria-expanded', 'false');
  menuButton.querySelector('.sr-only').textContent = 'Open menu';
});

// Sections fade in as they come into view
const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } }), { threshold: .15 });
document.querySelectorAll('.reveal').forEach(el => io.observe(el));

const copyButton = document.querySelector('#copy');
copyButton?.addEventListener('click', () => { navigator.clipboard?.writeText('brew install --cask rajan9519/tap/heyvedu'); copyButton.textContent = 'Copied'; setTimeout(() => copyButton.textContent = 'Copy', 1500); });

// ---------- Analytics: download and GitHub clicks ----------
const track = (event, props) => window.posthog?.capture?.(event, props, { transport: 'sendBeacon' });
const linkLocation = (el) => el.closest('header') ? 'header' : el.closest('footer') ? 'footer' : el.closest('.hero') ? 'hero' : el.closest('.final') ? 'final_cta' : el.closest('section[id]')?.id || 'page';
document.addEventListener('click', (event) => {
  const link = event.target.closest('a[href]');
  if (!link) return;
  const { hostname, pathname, hash } = new URL(link.href, location.href);
  const props = { location: linkLocation(link), label: link.textContent.trim().slice(0, 60), href: link.href };
  if (hostname === 'app.heyvedu.com' && pathname.startsWith('/download')) track('download_clicked', { ...props, method: 'dmg' });
  else if (hostname === 'github.com' && pathname.startsWith('/rajan9519/heyvedu')) track('github_clicked', { ...props, target: hash.slice(1) || pathname.split('/').slice(3).pop() || 'repo' });
});
copyButton?.addEventListener('click', () => track('download_clicked', { location: linkLocation(copyButton), label: 'Copy Homebrew command', method: 'homebrew' }));
