# Montra website

The home page and changelog are prerendered Astro routes styled with Tailwind CSS.
Node.js 24 and npm are required. Run these commands from the repository root.

| Task | Command |
| --- | --- |
| Install dependencies | `npm ci --prefix website` |
| Start development preview | `npm run dev --prefix website` |
| Type-check Astro and TypeScript | `npm run check --prefix website` |
| Build the static site | `npm run build --prefix website` |
| Preview the production build | `npm run preview --prefix website` |

Open `/montra/` in the development or production preview. The build writes
static files to `website/dist`. Astro and Sharp generate optimized imagery.
The silent showcase uses VP9 WebM with an H.264 MP4 fallback and a WebP poster.

## GitHub Pages

The production URL is `https://rgradov.github.io/montra/`. The Pages source
for `rGradov/montra` is set to GitHub Actions, so website changes to `main`
deploy automatically. In a fork, select **Settings → Pages → Build and
deployment → Source → GitHub Actions**. To start a deployment manually from a
terminal with the authenticated GitHub CLI, run

```sh
npm run deploy --prefix website
```

For another static host, set `MONTRA_SITE_URL` to the host origin and
`MONTRA_SITE_BASE=/` for a root site or to its deployment subpath. Run the build
and publish the contents of `website/dist`. Configure the production URL
before building to generate matching canonical URLs and a sitemap.

## Releases

Update `src/data/site.ts` after publishing a Mac release. Its first entry
provides the home page version, the DMG link, and the latest changelog entry.
Add chapter start times and update the video description in
`src/components/Showcase.astro` when replacing the demo.
