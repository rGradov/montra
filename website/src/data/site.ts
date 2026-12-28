import releases from './releases.json';

export const repository = 'https://github.com/rGradov/montra';
export const brewCommand = 'brew install --cask rGradov/tap/mori';
const curatedHistory = [
  {
    version: '1.2.19', date: '2026-12-28',
    notes: [
      { topic: 'Scheduled payment preview', detail: 'Hover over a pending or scheduled expense in the same currency as the account to preview the balance after that payment. Montra animates the balance down and shows the deduction as a negative amount. Move the pointer away or change the filter to restore the current balance. No preview is shown when balances are masked, and Reduce Motion disables the count-down animation.' },
    ],
  },
  {
    version: '1.2.18', date: '2026-12-15',
    notes: [
      { topic: 'Analytics', detail: 'Switching between period, month, and year views is faster.' },
    ],
  },
  {
    version: '1.2.17', date: '2026-12-15',
    notes: [
      { topic: 'Icons', detail: 'Account, category, and transfer icons are larger. Your colors and emoji stay the same.' },
      { topic: 'Analytics', detail: 'Transitions are smoother and filters with no spending stay hidden.' },
    ],
  },
  {
    version: '1.2.16', date: '2026-12-15',
    notes: [
      { topic: 'iCloud', detail: 'Sync diagnostics include nested CloudKit error codes without record IDs or contents.' },
    ],
  },
  {
    version: '1.2.15', date: '2026-12-15',
    notes: [
      { topic: 'Period history', detail: 'Income totals now include transactions through the end of today.' },
      { topic: 'iCloud', detail: 'Deferred and duplicate sync requests no longer appear as new errors.' },
    ],
  },
  {
    version: '1.2.14', date: '2026-12-14',
    notes: [
      { topic: 'Transaction sheet', detail: 'The form stays the same height as you switch between Expense, Income, Transfer, and Adjustment. Each tab has an icon.' },
      { topic: 'Reduce Motion', detail: 'The form changes immediately when Reduce Motion is enabled. Otherwise, it slides between tabs.' },
    ],
  },
  {
    version: '1.2.13', date: '2026-12-14',
    notes: [
      { topic: 'Transaction tabs', detail: 'All operation types fit on one row. An underline marks the active tab, and the form updates as soon as you switch.' },
    ],
  },
  {
    version: '1.2.12', date: '2026-12-14',
    notes: [
      { topic: 'Balance adjustments', detail: 'Enter an account’s actual balance under New Transaction → Adjustment. Montra previews the difference and records a decrease as an expense or an increase as income. You can edit or delete the adjustment in history.' },
    ],
  },
  {
    version: '1.2.11', date: '2026-12-12',
    notes: [
      { topic: 'Maintenance', detail: 'Bug fixes and improvements. The Homebrew tap updates automatically from the notarized installer attached to this release.' },
    ],
  },
  {
    version: '1.2.10', date: '2026-12-11',
    notes: [
      { topic: 'iCloud conflicts', detail: 'Compare conflicting copies of a transaction, see how each would affect balances, and choose which to keep. The app protects transfers, linked plans, and transactions with ambiguous accounts.' },
      { topic: 'Sync status', detail: 'Montra requests downloads before uploading pending changes. Download and upload failures appear separately.' },
      { topic: 'Local API and MCP', detail: 'Both can preview and resolve transaction conflicts.' },
    ],
  },
  {
    version: '1.2.9', date: '2026-12-10',
    notes: [
      { topic: 'Pay periods', detail: 'Switch between pay periods in Overview.' },
      { topic: 'Year recap', detail: 'In December, opening the current year in Analytics shows its recap.' },
    ],
  },
  {
    version: '1.2.8', date: '2026-12-09',
    notes: [
      { topic: 'Update button', detail: 'The update button moves to the bottom center of the main window, above a short gradient. The sidebar stays in place.' },
    ],
  },
  {
    version: '1.2.7', date: '2026-12-09',
    notes: [
      { topic: 'Update check', detail: 'This build lets Montra 1.2.6 show the update button and install the next release. It contains no behavior changes.' },
    ],
  },
  {
    version: '1.2.6', date: '2026-12-09',
    notes: [
      { topic: 'Window width', detail: 'The main window stays 980 points wide. You can still resize its height.' },
      { topic: 'Update checks', detail: 'Montra checks for updates in the background when it opens. If an update is available, Update now appears at the bottom of the window. The menu still opens Sparkle.' },
      { topic: 'Language', detail: 'Choose System, Russian, or English under Settings → General. The change applies at the next launch, and Settings can restart the Mac app for you.' },
    ],
  },
];
// Preserve edited notes and fill the gap between app releases and translations.
const recent = releases.filter((release, index) =>
  index === 0 || release.date >= curatedHistory[0].date);
const recentVersions = new Set(recent.map(release => release.version));
export const releaseHistory = [
  ...recent.map(({ version, date }) =>
    curatedHistory.find(entry => entry.version === version) ?? {
      version, date,
      notes: [{ topic: 'Update', detail: 'See the release on GitHub for details.' }],
    }),
  ...curatedHistory.filter(entry => !recentVersions.has(entry.version)),
];
export const latestRelease = releaseHistory[0];
export const downloadUrl = releases[0].downloadUrl;

export function sitePath(path = '') {
  return `${import.meta.env.BASE_URL.replace(/\/$/, '')}/${path}`;
}
