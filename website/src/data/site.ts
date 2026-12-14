export const repository = 'https://github.com/rGradov/montra';
export const brewCommand = 'brew install --cask rGradov/tap/mori';
export const releaseHistory = [
  {
    version: '1.2.14', date: '2026-12-14', title: 'A smoother transaction sheet',
    notes: ['Switch between Expense, Income, Transfer and Adjustment in a fixed-height sheet. Each tab has an icon, and Montra respects Reduce Motion.'],
  },
  {
    version: '1.2.13', date: '2026-12-14', title: 'Transaction types in one row',
    notes: ['New Transaction keeps every operation type on a single line and highlights the selected tab.'],
  },
  {
    version: '1.2.12', date: '2026-12-14', title: 'Adjust an account balance',
    notes: ['Enter an actual balance and preview the difference before saving. The adjustment appears in history and can be edited or deleted.'],
  },
  {
    version: '1.2.11', date: '2026-12-12', title: 'Maintenance update',
    notes: ['Bug fixes and improvements. Homebrew updates from the notarized disk image.'],
  },
  {
    version: '1.2.10', date: '2026-12-11', title: 'Resolve iCloud conflicts',
    notes: ['Compare two versions of a transaction, preview the effect on balances, and choose which one to keep. Conflict resolution is also available through the Local API and MCP.', 'iCloud shows upload and download failures separately.'],
  },
  {
    version: '1.2.9', date: '2026-12-10', title: 'Browse previous pay periods',
    notes: ['Move between salary periods from Overview. In December, Analytics opens a year recap for the current year.'],
  },
  {
    version: '1.2.8', date: '2026-12-09', title: 'Find updates in the main window',
    notes: ['The update button now appears at the bottom center of the app while the sidebar stays available.'],
  },
  {
    version: '1.2.7', date: '2026-12-09', title: 'Verify the update flow',
    notes: ['This release let users of 1.2.6 confirm that the new update button could install the next build.'],
  },
  {
    version: '1.2.6', date: '2026-12-09', title: 'Language preference and launch updates',
    notes: ['Choose System, English, or Russian in Settings. Montra checks for updates in the background on launch and keeps a fixed window width.'],
  },
];
export const latestRelease = releaseHistory[0];
export const downloadUrl = `${repository}/releases/download/v${latestRelease.version}/Montra-${latestRelease.version}.dmg`;

export function sitePath(path = '') {
  return `${import.meta.env.BASE_URL.replace(/\/$/, '')}/${path}`;
}
