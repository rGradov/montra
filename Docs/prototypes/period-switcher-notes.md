# Period switcher prototype

`period-switcher.html` is an interactive approval prototype of the Overview
period control. It is not app code: it opens in a browser, uses mock data, and
must not be shipped inside the app bundle.

The owner's screenshot is the current «Периоды» sheet, opened from the date
pill on Overview (`12 нояб. — 14 дек.`). That sheet edits the payday rule and
one month's boundaries. It does not change which month Overview shows.
Overview is hard-wired to `PeriodService.currentPeriod`. The nearby-period
rows only load dates into the editor, and «Сохранить период» stays disabled
until those dates change. Payday is already in Settings, so the sheet repeats
it. On a short window the footer covers the list.

## Open it

```bash
open Docs/prototypes/period-switcher.html
```

The menu is open on load, on the month that contains 10 Dec 2026. The dev bar
toggles dark/light and resets the demo. `←` / `→` step months. `Esc` or a
click outside closes the menu.

## What it proposes

1. **The pill switches the month.** Chevrons step to the previous or next
   period immediately. The date in the middle opens a list. Choosing a row
   closes the list and Overview follows: subtitle, «Расходы за период», the
   period card, and the operations in that window. The account balance does
   not move — it is money on the accounts today.
2. **The list has one job.** «Показать на обзоре». The month that contains
   today is badged «сейчас». The month on screen has a check. A month whose
   bounds differ from the payday window is badged «сдвинут» (the app says
   «ручной» today). «К текущему» appears only when the screen is on another
   month. There is no «Готово» and no disabled Save.
3. **Boundaries are a second step.** «Границы этого периода» edits the month
   already on screen. Neighbours move with it so the timeline stays continuous,
   the same rule as `PeriodService.update`. The hint names the neighbour ranges
   before save. «Вернуть по правилу» snaps that month to the payday window with
   the largest overlap (so a start pulled earlier still returns to this month).
4. **Payday stays in Settings.** The menu does not repeat the rule, the
   stepper, or «Пересчитать». The reset toast says the day itself is changed
   in Settings.

The demo clock and the shifted months match the screenshot: payday on the
15th, `15 окт. — 11 нояб.` (28 days, shifted), `12 нояб. — 14 дек.` (33 days,
contains today, 5 days left inclusive).

## Deliberate differences

- **Session view, not a stored period.** Reopening the app would show the
  month that contains today. The prototype does not persist the choice.
- **«сдвинут» is derived.** A month is shifted when its bounds differ from the
  payday window with the greatest overlap. The app stores `isManual` and keeps
  it until that month is reset, even after a neighbour drag lands it back on
  the rule.
- **Operations and Analytics are out of this control.** Analytics already has
  its own chevrons. The operations list in the prototype is only there so a
  switch is visible. The Operations screen is a separate task.
- **Light and dark use the app tokens.** Onest for words, SF Rounded for
  figures. The Onest file is the one in `Montra/Resources/Fonts`.

## Porting to Swift, after approval

| Prototype | Where it belongs |
|---|---|
| Viewed period for this launch | Overview state, default `PeriodService.currentPeriod` |
| Chevrons and list | Replace the Overview date pill. Do not open the rule editor |
| Subtitle, spend, period card | `OverviewView` reads the viewed period |
| Bounds and neighbour drag | Keep `PeriodService.update`. Reach it from «Границы» |
| Payday, length, recalculate | Stay in Settings |
| Strings | `Localizable.xcstrings`, `ru` and `en` |

`PER-07` and the header copy in `PER-02` assume the header always names the
current period. A viewed month that is not current changes those checks.
No new persisted field is required if the choice dies with the session.

## Approved additions

The list holds at most 12 periods. A period that ends before the first
transaction or plan is omitted, because it would be empty. A future period
appears only when it already contains one. The month that contains today is
always listed. With no records at all, that month is the only row.

The sidebar monthly recap follows the same month. A closed or future month is
played through its last day. The Local API recap stays the calendar-current
period.
