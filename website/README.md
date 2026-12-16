# Montra website

The home page, changelog and integration guide are prerendered in English and Russian.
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

## Languages and link previews

Open `/montra/ru/` for Russian. Each language switch keeps the current page.
The shared layout sets canonical links, alternate languages and a localized
1200 × 630 JPEG from `public/social/`. Both locales share the app recordings.

## Releases

Publishing a stable GitHub release triggers a Pages build on main. Every CI
build refreshes the release snapshot and validates the installer before
publishing. If verification fails, the existing site stays live. After fixing
a missing asset, rerun the Pages workflow.

Local builds use the checked-in snapshot without a network connection.
Run `npm run releases --prefix website` to refresh it before a local build.
The latest stable release must have a tag such as `v1.2.18` and an uploaded
`Montra-1.2.18.dmg`. The download links and software metadata update together.
Add detailed notes to `curatedHistory` in `src/data/site.ts` and `russianNotes`
in `src/data/ru.ts`. Until then, new entries link to the GitHub release.
