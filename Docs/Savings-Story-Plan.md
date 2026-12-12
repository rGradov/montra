# Use the transfer debit in savings stories

## Expected result

In period and year stories, report the amount set aside using the original
debit on the sending account. Keep the transfer out of purchase totals,
category rankings, heaviest spending days, and largest purchases.

For a transfer of 2,130.00 BYN to a savings account that receives 0.28138012 ETH,
show 2,130.00 Br in “Deposited” and, with zero withdrawals, “Saved.” Analytics
already shows this debit. The story currently values the receiving ETH leg
at 1,234.59 Br. Use synthetic fixtures for this example and leave real
transactions and suspected duplicates alone.

## Implementation

1. Read `AGENTS.md` and `.agents/skills/montra-feature-release/SKILL.md`.
   Start from a branch that includes the Analytics savings fix in PR #15
   (commit `f7e2271`). Check whether it has been merged before choosing the base.
2. In `Montra/Features/Analytics/AnalyticsEngine.swift`, extract or reuse the
   existing paired-transfer calculation. Match legs by `transferID` across
   the available operations. For a deposit, use the debit on the spending
   account. For a withdrawal, use the credit on the spending account.
   Use the date of that leg to assign the amount to a period. Count each
   matched transfer once. Exclude spending-to-spending and
   savings-to-savings transfers. Follow the Analytics treatment of missing
   legs and test it explicitly.
3. Use the amount in the selected display currency when it already matches
   the sending currency. For a debit in a different currency, retain the
   original amount and currency when presenting individual amounts. A single
   total across different source currencies requires a conversion of the
   source amounts or separate subtotals by currency. Confirm that display
   choice before expanding this task. In every case, avoid valuing a deposit
   by converting the destination asset back to the source currency.
4. Make `PeriodRecap.swift` and `YearRecap.swift` use the shared transfer
   totals for deposits, withdrawals, and net savings. Keep the purchase-only
   inputs to the stories. Switching on `includeSavingsTransfers` for the
   whole story snapshot would also change expenses, chart data, and purchase
   rankings. Reuse the existing investment set-aside rule in `YearRecap`
   for separately recorded investment operations. A paired transfer to an
   investment or crypto account marked as savings is already a deposit.
   Avoid counting it again as an investment set-aside. If period stories
   should also include separately categorized investment operations, reuse
   that rule and explicitly cover the change in tests. For unmarked accounts,
   use existing classification and avoid inferring account purpose from a name.
5. Review the existing Local API period-recap fields in
   `Montra/Integration/LedgerAPI.swift` and their MCP equivalents. Keep the
   response shape when possible. Update both integration docs and smoke
   assertions if `savings_in`, `savings_out`, or net savings change meaning.
   This calculation can use existing transfer pairs and savings flags, so
   the backup schema can stay compatible. Add both Russian and English
   translations for any new labels.

## Verification and release

1. Add a regression in `Montra/Snapshot/SelfTest.swift` using the BYN-to-ETH
   example above. Check that Analytics and the period and year savings cards
   agree on the deposit. Check that the largest purchase and purchase-only
   totals still exclude the transfer. Cover a withdrawal, an internal
   savings transfer, and an investment set-aside alongside a savings transfer.
2. Build Debug and require `ALL CHECKS PASSED` from `-selftest`. Compare demo
   snapshots for the savings and largest-purchase cards. Run the MCP fixture
   and smoke tests if the recap API result changes.
3. Run `Scripts/make-dmg.sh savings-story --open` and
   `python3 Scripts/audit-feature-sync.py --require-dmg`. Keep the marketing
   version fixed. Report the DMG, checks, and draft PR. Use demo data in any
   screenshots attached to the PR.

## Handoff status

The working change shares the Analytics debit and credit calculation with
both stories while keeping purchase totals separate. Cross-currency
regressions cover the period card, year card, and recap MCP response. The
existing display-currency conversion still applies to the spending-account
leg if its currency differs from the selected display currency.

If interrupted, inspect the working diff and resume with Verification and
release above. Check `/tmp/montra-story-test.log`,
`/tmp/montra-story-smoke.log`, and `/tmp/montra-story-dmg.log` for completed
checks. Do not publish an installer before the checks pass.

Implementation commit: `252ebd4`. Draft PR: https://github.com/rGradov/montra/pull/16.
Debug self-test passed all 355 checks. HTTP and MCP smoke passed.
Compared period and year savings and largest-purchase snapshots against the
prior demo captures. The captures match. The cross-currency regressions
exercise the numerical correction separately.

Release verification completed. The signed and mounted installer is
`build/Montra-1.2.9-savings-story.dmg`. The release self-test passed and the
DMG synchronization audit reported zero warnings and zero failures.
