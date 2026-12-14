import sitemap from '@astrojs/sitemap';
import tailwindcss from '@tailwindcss/vite';
import { defineConfig } from 'astro/config';
import { fileURLToPath } from 'node:url';

export default defineConfig({
  site: process.env.MONTRA_SITE_URL || 'https://rgradov.github.io',
  base: process.env.MONTRA_SITE_BASE ?? '/montra/',
  output: 'static',
  trailingSlash: 'always',
  devToolbar: { enabled: false },
  integrations: [sitemap()],
  vite: {
    plugins: [tailwindcss()],
    server: {
      fs: {
        allow: [
          './',
          '../LICENSE',
          '../Docs/screenshots/overview.png',
          '../Montra/Resources/Assets.xcassets/AppIcon.appiconset/icon_256.png',
        ].map((path) => fileURLToPath(new URL(path, import.meta.url))),
      },
    },
  },
});
