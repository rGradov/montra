---
title: Local API and MCP
description: Enable the Montra Local API, run your first request, and connect your MCP client.
---

## List accounts from Terminal

Montra saves its API token in Application Support. This example passes the token to curl through stdin and returns your accounts as JSON.

```bash
{
  printf 'Authorization: Bearer '
  cat "$HOME/Library/Application Support/Montra/LocalAPI/token"
  printf '\n'
} | curl --noproxy 127.0.0.1 --silent --show-error --fail-with-body \
  --header @- --json '{"action":"list_accounts"}' \
  http://127.0.0.1:8766/v1/commands
```

If the connection fails, check that Montra is open and Local API is enabled. A `401` means Montra rejected the token.

### Use a request ID for writes

Generate a new UUID for each transaction you create. Put it in `request_id` and reuse it if you retry that transaction with the same inputs. The read-only account request above needs no request ID.

```bash
uuidgen
```
