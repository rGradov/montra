# Montra MCP

FastMCP gives Codex access to Montra's local HTTP API. Other apps can call the API
directly. [API setup and HTTP examples](../Docs/Local-API.md)

## Setup

Build and launch Montra. Complete onboarding and enable **Local API** under
**Settings → Integration** or from the menu bar. Keep Montra running during
imports. FastMCP reads the token from a private file created by the app.

FastMCP requires `uv` and Python 3.12–3.14. Run these commands from the repository root.

```bash
uv sync --project mcp --locked --python 3.13
codex mcp add montra -- "$PWD/mcp/run.sh"
codex mcp list
```

In the Codex desktop app, select **MCP servers → Add server → STDIO** and enter
the absolute path to `mcp/run.sh`. If the server already uses this command, restart
Codex. Set `default_tools_approval_mode = "writes"` in the Codex configuration to
require approval for writes. [Codex MCP documentation](https://learn.chatgpt.com/docs/extend/mcp?surface=cli)

## Importing PDF statements

Give local Codex the path to the statement and ask it to prepare the import.

> Read this PDF statement and prepare an import into the Card account in Montra
> in BYN. Reconcile the amounts and count of posted transactions with the
> statement. Show a preview and possible duplicates. Import after I confirm.

1. Match the account and currency with `list_accounts`, and use
   `list_categories` for categories. Use the debit or credit amount in the account
   currency. When creating an account for a full history, use the opening balance
   immediately before the first imported transaction.
2. Extract posted transactions. Skip totals and balances. Flag ambiguous rows,
   transfers between the user's own accounts, and differences between purchase
   and posting dates for review. If the statement gives only a date, use noon in
   the statement's time zone and disclose this choice. Include seconds and an
   offset, for example `2026-11-09T12:00:00+03:00`.
3. Call `preview_import` for one account and currency, with at most 100 rows per
   batch. Pass each amount as a positive decimal string with a period. BTC supports
   up to eight decimal places and other currencies support up to two. The row kind
   determines the sign. Categories are optional. Create accounts and categories
   when requested by the user.
4. Show the row count, total expenses and income, already imported rows, and
   potential matches. Review possible duplicates with the user using
   `list_operations` and remove confirmed duplicates from the batch. After review,
   use `allow_possible_duplicate: true` on the specific row for distinct payments
   with the same amount. Get a fresh preview after any change to the batch.
5. After confirmation, call `import_operations` with the same batch and
   `preview_token`. The app saves the batch in one transaction. The tool returns
   counts for newly created and already imported transactions.

### Duplicate detection

Use a consistent `source` for each bank or statement format, such as
`bank-statement`. Set `external_id` to the bank's stable transaction ID. If none
exists, use a stable statement ID and the original row number. Reuse the same values
on subsequent imports. For rows without bank IDs across different documents, review
matches on account, local date, amount, and kind. Different posting dates or amounts
can hide duplicates, so also compare overlapping statements against the originals.
A retry with the same ID and changed financial fields is rejected.

The server accepts structured rows. The assistant in chat reads the PDF. The server has no built-in OCR. For
scanned statements, verify the recognized amounts before importing.

## Tools

| Tool | Action |
| --- | --- |
| `get_reminder_settings` | Reads the four macOS reminder preferences |
| `update_reminder_settings` | Optionally sets `overdue_enabled`, `overdue_time`, `inactivity_enabled`, `inactivity_time`. Times use local 24-hour `HH:mm`. Grant notification permission in Montra |
| `status` | Returns the version and commands available in the running app |
| `get_period_recap` | Optional `period_id` (UUID). Defaults to the current financial period, including manual boundaries. An explicit ID can select a past period. The current period includes recorded transactions dated through today in Montra’s local time zone. Returns `recap` with period dates, display currency, income, expenses, savings in/out, net saved, the largest visible expense and ranked totals in `spending_by_category`. Deposits use the spending account debit and withdrawals use the spending account credit, in the corresponding account currency. `savings_by_currency` groups the original amounts by currency code. The scalar `savings_in`, `savings_out`, and `saved` fields represent the display currency subtotal. Transfers are excluded from purchase totals and rankings. With no current period, the default returns `recap: null`. |
| `list_accounts`, `get_balances`, `list_categories` | Lists accounts, totals by currency, categories, and subcategories |
| `list_operations` | Searches one or all accounts with filters and pagination |
| `create_account`, `create_category` | Creates an account with optional `is_savings` and `is_hidden_from_overview`, or a category or subcategory using `parent_id` |
| `create_operation` | Creates one transaction. Save `request_id` and reuse it on retry |
| `create_adjustment` | Reconciles `account_id` with the verified `actual_balance` in its currency. Accepts an optional `note`. Save `request_id` for retries |
| `update_adjustment` | Replaces the difference for an existing `operation_id` using the new `actual_balance`. An omitted `note` is preserved |
| `recategorize_operations` | Moves 1 to 100 selected expenses or income transactions to a category or subcategory of the same kind |
| `create_transfer`, `get_transfer` | Records a transfer between accounts and reads both sides |
| `create_plan`, `list_plans` | Creates a recurring payment and lists occurrences |
| `link_plan`, `record_plan` | Links a plan to an existing transaction or records it as a new one |
| `preview_import`, `import_operations` | Previews and writes a batch |
| `preview_delete_account`, `delete_account` | Previews and deletes an account with its transactions and plans |
| `preview_delete_operations`, `delete_operations` | Previews and deletes transactions, including both sides of a transfer |
| `list_operation_conflicts`, `resolve_operation_conflict` | Compare copies of an operation and the effect on balances. After confirmation, keep the selected version using its preview token. Transfers, linked plans, and ambiguous accounts are protected |
| `preview_delete_plan`, `delete_plan` | Previews and deletes an occurrence or series while preserving linked transactions |

To delete accounts, transactions, or plans, enable **Allow Deletion via API**
under **Settings → Integration** or in the Montra menu bar. Show the preview and
submit its token after the user confirms. If the data changes, get a new preview.

For balance reconciliation, send the actual balance as a signed decimal string.
When Montra shows 309 and the actual balance is 306, send `"306"`. The operation
is recorded as `adjustment` with amount `"-3"`. Read both signs with
`list_operations(kind="adjustment")`. Negative adjustments also appear under
`expense` and positive adjustments under `income`. Use the ordinary operation
preview and deletion tools to remove an adjustment.

## Connecting to ChatGPT in a browser

Codex connects directly to local `stdio`. For browser-based ChatGPT, connect the
same `mcp/run.sh` through OpenAI Secure MCP Tunnel if your workspace supports
custom MCP servers. Set up a tunnel, get a dedicated key for `tunnel-client`, and
confirm access in ChatGPT. Use the absolute path to `mcp/run.sh` as
`--mcp-command` in the tunnel profile and select **Tunnel** when adding the server.
Run the tunnel client on the Mac. [Secure MCP Tunnel guide](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels)

## Verification

```bash
./mcp/tests/build-fixture.sh
mcp/.venv/bin/python mcp/tests/smoke.py
```

The test exercises HTTP and MCP against the same in-memory SwiftData store. It
covers authorization, previews, retries, legacy IDs, and account deletion.

### Editing planned payments

`update_plan` accepts `plan_id`, optional `scope` (`occurrence` by default or `series`),
and changed fields only: `amount` (positive decimal string), `category_id` or
`clear_category`, `place`, `note`, and `date` (single occurrence only).
Series edits include overdue payments and skip linked payments. Returns `plan` and
`updated_plan_count`. Use the existing preview and delete actions for deletion.
