import { writeFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { setTimeout as wait } from 'node:timers/promises';

const repo = 'rGradov/montra';

// Keep only metadata that is safe to embed in page URLs and JSON-LD.
export function installer(release) {
  const version = /^v(\d+\.\d+\.\d+)$/.exec(release.tag_name)?.[1];
  if (!version || release.draft || release.prerelease) return;
  const filename = `Montra-${version}.dmg`;
  const downloadUrl = `https://github.com/${repo}/releases/download/v${version}/${filename}`;
  const ready = release.assets.some(asset =>
    asset.name === filename && asset.state === 'uploaded' && asset.size > 0 &&
    asset.browser_download_url === downloadUrl);
  if (!ready || !release.published_at) return;
  return { version, date: new Date(release.published_at).toISOString().slice(0, 10), downloadUrl };
}

async function load(path) {
  const headers = { Accept: 'application/vnd.github+json' };
  if (process.env.GITHUB_TOKEN) headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  const response = await fetch(`https://api.github.com/repos/${repo}/releases${path}`, {
    headers, signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error(`GitHub Releases returned ${response.status}`);
  return response.json();
}

async function sync() {
  const current = await load('/latest');
  const latest = installer(current);
  if (!latest) throw new Error('The latest release has no matching Montra installer');
  const releases = [];
  for (let page = 1; ; page++) {
    const batch = await load(`?per_page=100&page=${page}`);
    releases.push(...batch.map(installer).filter(Boolean));
    if (batch.length < 100) break;
  }
  const expected = process.env.EXPECTED_TAG;
  if (expected && !releases.some(item => 'v' + item.version === expected)) {
    throw new Error('Waiting for the published release and its DMG to appear on GitHub');
  }
  if (expected && expected !== current.tag_name) {
    const published = await load('/tags/' + encodeURIComponent(expected));
    if (published.published_at > current.published_at) {
      throw new Error('Waiting for GitHub to update the latest release');
    }
  }
  const records = [latest, ...releases.filter(r => r.version !== latest.version)];
  await writeFile(new URL('../src/data/releases.json', import.meta.url), JSON.stringify(records, null, 2) + '\n');
  console.log(`Latest verified installer: ${latest.downloadUrl}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  for (let attempt = 1; ; attempt++) {
    try {
      await sync();
      break;
    } catch (error) {
      if (attempt >= 5) throw error;
      console.warn(error.message);
      await wait(attempt * 3000);
    }
  }
}
