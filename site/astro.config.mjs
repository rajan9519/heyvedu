// @ts-check
import { defineConfig } from 'astro/config';

export default defineConfig({
  site: 'https://heyvedu.com',
  // Every page URL ends with a slash: /privacy/, /docs/install/
  trailingSlash: 'always',
  build: { format: 'directory', inlineStylesheets: 'always' },
});
