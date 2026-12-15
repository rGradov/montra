---
title: Local API and MCP
description: Read your Montra accounts from a Mac script or connect your ledger to Codex.
---

## Enable the Local API

Finish setting up Montra, then turn on **Local API** in **Settings → Integration**. Keep Montra running on the same Mac as your script or MCP client. Both connect to `127.0.0.1:8766`.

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

## Connect Codex with MCP

Install `uv`, then clone the Montra repository and set up the MCP bridge. It reads the same token file automatically.

```bash
git clone https://github.com/rGradov/montra.git
cd montra
uv sync --project mcp --locked --python 3.13
```

If you use Codex CLI, register the bridge from the same directory.

```bash
codex mcp add montra -- "$PWD/mcp/run.sh"
codex mcp list
```

In the Codex desktop app, open **MCP servers → Add server → STDIO** and enter the absolute path to `mcp/run.sh` from your clone.

Ask Codex to read your accounts in a new session.

> List my Montra accounts and show each balance in its original currency. Do not make any changes.

[Local API command reference](https://github.com/rGradov/montra/blob/main/Docs/Local-API.md) · [MCP tool list and statement imports](https://github.com/rGradov/montra/tree/main/mcp)
