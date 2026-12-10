# Financial period stories for macOS

The story plays the salary period that is open right now. Dates come from the
saved `Period` bounds, including a boundary the user moved by hand. Amounts
stop at the current instant. `PeriodRecap` and `get_period_recap` already share
that window. Playback, progress, and PNG pixels are derived and are not stored.

## Reference

Source: `Запись экрана — 2026-12-10 в 13.48.13.mov` (Purge year recap, 45.6 s,
2184×1776). Sampled every 2 seconds. Copy the choreography, not the disk-cleanup
words or the orange palette. Montra uses category colors, `AppColors.Chart`,
the sidebar indigo, Onest, SF Rounded figures, `MoriStillLayer`, and
`MontraArtwork`.

| Time | Frame | What happens |
|---|---|---|
| 0 s | Sheet opens empty over the app | A large paper sheet, close control at the top right |
| 2 s | Cover | A color mosaic has assembled. A centered card shows the title and a forward pill |
| 4–10 s | First stat | The left mosaic grows tile by tile. The right side counts a huge figure, then the unit, then the sentence. One thin progress segment fills |
| 12–14 s | Next stat | The previous scene leaves. The next sentence reveals after the figure |
| 16–22 s | Later stats | Same rhythm. One scene leads with an icon instead of a mosaic count |
| 24–30 s | Another stat, then a short letter | The mosaic is replaced, then the copy settles |
| 32–40 s | Share | The timer stops. A portrait poster sits on the left. The right side has a title, thumbnails, share, copy, download, and replay |
| 42 s | Dismiss | The sheet is gone and the underlying window is back |

Chrome that must stay: hairline segmented progress on the top edge, close at
the top right, and a footer inside the sheet (dates, “автор Mori”, the Montra
logo, back, pause, next). The footer is not a second toolbar under the sheet.
Arrow keys must not use `keyboardShortcut`, because that fights button focus.
A local key monitor ignores key repeat. The left and right quarters of the
sheet also move between scenes.

## Scenes

1. Cover, about 3.2 s. Mosaic, centered title, dates, Mori, and “Watch”.
2. Income. One hero figure counted from zero, then the sentence.
3. Spending, including a zero total. The label stays visible.
4. Largest expense. Skipped when there is no expense. Icon, amount, category, date.
5. Savings. Deposits and withdrawals appear first, then the net. A net withdrawal changes the title. No transfers uses the quiet savings sentence.
6. Share. Holds. A thumbnail picks the poster to copy, share, or save.

An empty period is cover, one quiet scene, and share. The sidebar card stays
under the logo and shows the current period’s dates. It opens even when that
period has no transactions yet.

The same poster view draws the stage and the 1080×1350 PNG. The file is the
settled card: mosaic, figure, sentence, dates, “автор Mori”, and the Montra
logo. No progress, buttons, or cursor. Hidden balances apply on screen and in
the file. The save panel pauses the clock.

## Gaps this pass replaces

The previous player was a 360×450 card with the controls underneath. `progress`
advanced and was never drawn. Arrow keys were button shortcuts. `PeriodStoryShare`
was referenced and not defined, and the cover strings were missing, so the tree
did not build. The purple sidebar banner is not part of the sheet and comes
back off so the card sits in the normal sidebar.

## Critic

The first stills matched the sheet, but the count-up could not run: `reveal` was not
`animatableData`, so tiles faded together and the figure jumped. The cover PNG also
drew the Watch button. The progress fill depended on a `GeometryReader` inside an
overlay. Those three are fixed: the poster is `Animatable`, export omits the button,
and each segment scales from the leading edge. Scene removal is opacity and offset only.

## Verification

- Scene order, the skipped expense slide, the empty period, mosaic bounds, and PNG pixel size are self-test checks.
- Snapshots: the settled sheet, the share screen, and light, dark, and masked posters.
- `-selftest`, MCP smoke, the sync audit, and a `period-stories` DMG.
