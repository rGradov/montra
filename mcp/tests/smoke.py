"""Test both the native HTTP API and FastMCP against an in-memory SwiftData store."""

import asyncio
import http.client
import json
import socket
import subprocess
from contextlib import contextmanager
from datetime import datetime, timedelta
from decimal import Decimal
from pathlib import Path
from uuid import UUID, uuid4, uuid5

from fastmcp import Client
from fastmcp.client.transports import StdioTransport

ROOT = Path(__file__).resolve().parents[1]
TOKEN = "a" * 64


def http_command(port: int, payload: dict, token: str | None = TOKEN, **headers) -> tuple[int, dict]:
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
    try:
        headers["Content-Type"] = "application/json"
        if token is not None:
            headers["Authorization"] = f"Bearer {token}"
        conn.request("POST", "/v1/commands", json.dumps(payload), headers)
        response = conn.getresponse()
        return response.status, json.loads(response.read())
    finally:
        conn.close()


@contextmanager
def fixture(allow_delete: bool = False, conflict: bool = False):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    child = subprocess.Popen([
        ROOT / ".build" / "montra-http-fixture", str(port), str(int(allow_delete)), *(["conflict"] if conflict else []),
    ])
    try:
        yield port
    finally:
        child.terminate()
        child.wait(timeout=5)


async def wait_for_fixture(port: int, allow_delete: bool) -> None:
    for _ in range(50):
        try:
            status, data = http_command(port, {"action": "status"})
        except OSError:
            await asyncio.sleep(0.1)
            continue
        assert status == 200 and data["version"] == 1
        assert data["account_delete_enabled"] == data["entry_delete_enabled"] == allow_delete
        return
    raise RuntimeError("HTTP fixture did not start.")


def client(port: int) -> Client:
    return Client(StdioTransport(
        command=str(ROOT / "run.sh"), args=[],
        env={"MONTRA_API_PORT": str(port), "MONTRA_API_TOKEN": TOKEN},
    ))


async def exercise(port: int) -> None:
    async with client(port) as mcp:
        async def call(tool: str, **args) -> dict:
            return (await mcp.call_tool(tool, args)).data

        async def reject(tool: str, expected: str, **args) -> None:
            result = await mcp.call_tool(tool, args, raise_on_error=False)
            assert result.is_error and expected in result.content[0].text, result

        tools = {tool.name: tool for tool in await mcp.list_tools()}
        defaults = {
            "overdue_enabled": False, "overdue_time": "09:00",
            "inactivity_enabled": False, "inactivity_time": "20:00",
        }
        assert await call("get_reminder_settings") == defaults
        patch = {"overdue_enabled": True, "overdue_time": "08:15"}
        expected = defaults | patch
        assert await call("update_reminder_settings", **patch) == expected
        assert await call("update_reminder_settings", **patch) == expected
        await reject("update_reminder_settings", "HH:mm", overdue_enabled=False, inactivity_time="24:00")
        assert await call("get_reminder_settings") == expected
        capabilities = await call("status")
        assert set(tools) == set(capabilities["actions"])
        assert tools["preview_import"].annotations.readOnlyHint
        assert tools["delete_account"].annotations.destructiveHint

        accounts = (await call("list_accounts"))["accounts"]
        assert len(accounts) == 1 and accounts[0]["balance"] == "25"
        account_args = {
            "name": "Тест EUR", "currency": "EUR", "initial_amount": "50.25",
            "is_savings": True, "is_hidden_from_overview": True, "icon_name": "💳",
        }
        created = await call("create_account", **account_args)
        assert created["created"]
        assert created["account"]["is_savings"] is True
        assert created["account"]["is_hidden_from_overview"] is True
        assert created["account"]["icon_name"] == "💳"
        assert not (await call("create_account", **account_args))["created"]
        await reject("create_account", "already has this name",
                     **{**account_args, "is_hidden_from_overview": False})
        account_id = created["account"]["id"]

        category_args = {"name": "Кофе", "kind": "expense"}
        category = (await call("create_category", **category_args))["category"]
        assert (await call("list_categories"))["categories"] == [category]
        assert not (await call("create_category", **category_args))["created"]
        parent_args = {"name": "Обязательные", "kind": "expense", "is_mandatory": True}
        parent = (await call("create_category", **parent_args))["category"]
        child_args = {**category_args, "parent_id": parent["id"]}
        child = (await call("create_category", **child_args))["category"]
        assert child["id"] != category["id"] and child["parent_id"] == parent["id"]
        assert child["effective_is_mandatory"] and not child["is_mandatory"]
        assert not (await call("create_category", **child_args))["created"]
        await reject("create_category", "top-level", **{**child_args, "parent_id": child["id"]})

        first = {
            "external_id": 'строка/"1"💳', "date": "2026-11-09T12:30:00+03:00",
            "kind": "expense", "amount": "5.50", "category_id": child["id"], "place": "Тест",
        }
        second = {"external_id": "row-2", "date": first["date"], "kind": "income", "amount": "20.25"}
        batch = {"account_id": account_id, "currency": "EUR", "source": "test-bank", "rows": [first, second]}
        status, preview = http_command(port, {"action": "preview_import", **batch})
        assert status == 200
        assert preview == await call("preview_import", **batch)
        old_id = uuid5(UUID(account_id), json.dumps(["statement:test-bank", first["external_id"]]))
        assert preview["rows"][0]["operation_id"] == str(old_id)
        assert preview["to_create"] == 2 and preview["needs_review"] == 0
        assert preview["income_to_create"] == "20.25" and preview["expense_to_create"] == "5.5"
        assert (await call("list_operations", account_id=account_id))["total"] == 0

        commit = {**batch, "preview_token": preview["preview_token"]}
        await reject("import_operations", "preview changed", **{**commit, "rows": [first]})
        await reject("import_operations", "Choose an existing category", **{
            **commit, "rows": [first, {**second, "category_id": category["id"]}],
        })
        await reject("preview_import", "Currency mismatch", **{**batch, "currency": "USD"})
        await reject("preview_import", "Duplicate external IDs", **{**batch, "rows": [first, first]})
        await reject("preview_import", "decimal places", **{**batch, "rows": [{**first, "amount": "0.001"}]})
        await reject("preview_import", "valid timestamp", **{
            **batch, "rows": [{**first, "date": "2026-02-31T12:00:00+03:00"}],
        })
        assert (await call("list_operations", account_id=account_id))["total"] == 0

        assert (await call("import_operations", **commit))["created"] == 2
        retry = await call("import_operations", **commit)
        assert retry["created"] == 0 and retry["already_imported"] == 2
        await reject("preview_import", "conflicts", **{**batch, "rows": [{**first, "amount": "6.50"}]})

        duplicate = {**batch, "rows": [{**first, "external_id": "different-id"}]}
        overlap = await call("preview_import", **duplicate)
        assert overlap["needs_review"] == 1 and overlap["to_create"] == 0
        await reject("import_operations", "Possible duplicates", **duplicate, preview_token=overlap["preview_token"])

        page = await call("list_operations", account_id=account_id, limit=1)
        assert page["account"]["balance"] == "65" and page["total"] == 2 and page["next_offset"] == 1
        assert page["operations"][0]["date"] == "2026-11-09T09:30:00Z"
        search = await call("list_operations", query="Тест кофе", category_id=parent["id"], kind="expense")
        assert search["total"] == 1 and search["operations"][0]["id"] == str(old_id)

        delete_preview = await call("preview_delete_account", account_id=account_id)
        assert delete_preview["operation_count"] == 2

        operation = {"kind": "expense", "amount": "0.01", "date": "2026-11-10T12:00:00+03:00"}
        single = {"account_id": account_id, "currency": "EUR", "request_id": str(uuid4()), "operation": operation}
        concurrent = await asyncio.gather(call("create_operation", **single), call("create_operation", **single))
        assert sorted(result["created"] for result in concurrent) == [0, 1]

        ledger = await call("list_operations", account_id=account_id)
        expenses = [row for row in ledger["operations"] if row["kind"] == "expense"]
        expense_ids = [row["id"] for row in expenses]
        income_id = next(row["id"] for row in ledger["operations"] if row["kind"] == "income")
        recategorize = {"operation_ids": expense_ids, "category_id": category["id"]}
        await reject("recategorize_operations", "same kind", **{**recategorize, "operation_ids": [*expense_ids, income_id]})
        await reject("recategorize_operations", "category of kind income", operation_ids=[income_id], category_id=category["id"])
        await reject("recategorize_operations", "not found", **{**recategorize, "operation_ids": [*expense_ids, str(uuid4())]})
        await reject("recategorize_operations", "distinct operation IDs", **{**recategorize, "operation_ids": [expense_ids[0]] * 2})
        assert await call("list_operations", account_id=account_id) == ledger

        status, updated = http_command(port, {"action": "recategorize_operations", **recategorize})
        expected = [{**row, "category": category} for row in expenses]
        assert status == 200 and updated == {"updated_count": 2, "operations": expected}
        assert await call("recategorize_operations", **recategorize) == {"updated_count": 0, "operations": expected}
        refreshed = await call("list_operations", account_id=account_id)
        assert refreshed["account"] == ledger["account"] and refreshed["total"] == ledger["total"]
        assert [row for row in refreshed["operations"] if row["kind"] == "expense"] == expected
        restored = await call("recategorize_operations", operation_ids=[str(old_id)], category_id=child["id"])
        assert restored["updated_count"] == 1 and restored["operations"][0]["category"] == child

        transfer_args = {
            "source_account_id": accounts[0]["id"], "destination_account_id": account_id,
            "request_id": str(uuid4()), "date": operation["date"], "sent": "10",
        }
        await reject("create_transfer", "received amount", **transfer_args)
        transfer_args["received"] = "3.00"
        transfer = await call("create_transfer", **transfer_args)
        assert transfer["created"] and not (await call("create_transfer", **transfer_args))["created"]
        await reject("create_transfer", "different or incomplete transfer", **{**transfer_args, "sent": "9"})
        pair = await call("get_transfer", transfer_id=transfer["transfer"]["id"])
        assert pair["complete"] and len(pair["operations"]) == 2
        assert (await call("list_operations", kind="transfer"))["total"] == 2
        assert (await call("list_operations", kind="income"))["total"] == 1
        current = (await call("get_period_recap"))["recap"]
        historical_id = "3b80bd27-2229-4238-8eab-3b22ef9fb700"
        assert current["period_id"] != historical_id
        assert current["savings_in"] == current["saved"] == "0"
        assert current == (await call("get_period_recap", period_id=current["period_id"]))["recap"]
        recap = (await call("get_period_recap", period_id=historical_id))["recap"]
        assert recap["currency"] == "EUR" and recap["income"] == "20.25" and recap["expenses"] == "5.5"
        assert recap["spending_by_category"][0]["amount"] == "5.5"
        assert recap["largest_expense"]["amount"] == "5.5" and recap["saved"] == "0"
        assert (await call("get_period_recap", period_id=recap["period_id"]))["recap"] == recap
        await reject("get_period_recap", "Period not found", period_id=str(uuid4()))
        balances = await call("get_balances")
        assert balances["totals"] == [{"currency": "BYN", "balance": "15"}, {"currency": "EUR", "balance": "67.99"}]
        operation_ids = [pair["operations"][0]["id"]]
        await reject("recategorize_operations", "Transfers cannot be recategorized",
                     operation_ids=[*expense_ids, *operation_ids], category_id=category["id"])
        removal = await call("preview_delete_operations", operation_ids=operation_ids)
        assert removal["operation_count"] == 2
        removed = await call("delete_operations", operation_ids=operation_ids, preview_token=removal["preview_token"])
        assert removed["deleted_operation_count"] == 2
        assert (await call("list_operations", kind="transfer"))["total"] == 0

        plan_args = {
            "account_id": account_id, "currency": "EUR", "request_id": str(uuid4()),
            "operation": {**operation, "amount": "2.50"},
            "frequency": "day", "end_date": "2026-11-12T12:00:00+03:00",
        }
        planned = await call("create_plan", **plan_args)
        assert planned["created"] and planned["plan_count"] == 3
        assert not (await call("create_plan", **plan_args))["created"]
        series = {"series_id": planned["series_id"]}
        plans = (await call("list_plans", **series))["plans"]
        assert len(plans) == 3 and (await call("list_operations", account_id=account_id))["total"] == 3
        first_plan, second_plan, third_plan = [row["id"] for row in plans]
        assert (await call("link_plan", plan_id=first_plan, operation_id=str(old_id)))["linked"]
        await reject("link_plan", "already linked", plan_id=second_plan, operation_id=str(old_id))
        edited = await call("update_plan", plan_id=third_plan, amount="760", note="Rent")
        assert edited["updated_plan_count"] == 1 and edited["plan"]["amount"] == "760"
        await reject("update_plan", "already linked", plan_id=first_plan, amount="810")
        await reject("update_plan", "single occurrence", plan_id=second_plan, scope="series", date=operation["date"])
        batch_edit = await call("update_plan", plan_id=third_plan, amount="810", scope="series")
        assert batch_edit["updated_plan_count"] == 2
        pending = (await call("list_plans", **series))["plans"]
        assert [p["amount"] for p in pending] == ["810", "810"] and pending[-1]["note"] == "Rent"
        await call("update_plan", plan_id=second_plan, amount="2.50", scope="series")
        fact = await call("record_plan", plan_id=second_plan, date=operation["date"])
        assert fact["created"]
        assert not (await call("record_plan", plan_id=second_plan, date=operation["date"]))["created"]
        assert (await call("list_plans", **series, status="linked"))["total"] == 2
        operations = [fact["operation"]["id"]]
        fact_removal = await call("preview_delete_operations", operation_ids=operations)
        assert fact_removal["linked_plan_count"] == 1
        assert (await call("delete_operations", operation_ids=operations, preview_token=fact_removal["preview_token"]))["reopened_plan_count"] == 1
        plan_preview = await call("preview_delete_plan", plan_id=third_plan, scope="series")
        assert plan_preview["plan_count"] == 3 and plan_preview["linked_operation_count"] == 1
        await reject("delete_plan", "plan changed", plan_id=third_plan, preview_token=plan_preview["preview_token"])
        assert (await call("delete_plan", plan_id=third_plan, scope="series", preview_token=plan_preview["preview_token"]))["deleted_plan_count"] == 3
        assert (await call("list_operations", account_id=account_id))["total"] == 3

        await reject("delete_account", "changed", account_id=account_id, preview_token=delete_preview["preview_token"])
        await call("create_plan", **{**plan_args, "request_id": str(uuid4())})
        foreign = await call("create_plan", **{
            **plan_args, "account_id": accounts[0]["id"], "currency": "BYN", "request_id": str(uuid4()),
            "end_date": operation["date"],
        })
        foreign_plan = (await call("list_plans", series_id=foreign["series_id"]))["plans"][0]
        await call("link_plan", plan_id=foreign_plan["id"], operation_id=str(old_id))
        latest = await call("preview_delete_account", account_id=account_id)
        assert latest["plan_count"] == 3 and latest["reopened_plan_count"] == 1
        status, deleted = http_command(port, {
            "action": "delete_account", "account_id": account_id, "preview_token": latest["preview_token"],
        })
        assert status == 200 and deleted["deleted_operation_count"] == 3 and deleted["deleted_plan_count"] == 3
        assert deleted["reopened_plan_count"] == 1
        pending = (await call("list_plans"))["plans"]
        assert len(pending) == 1 and pending[0]["id"] == foreign_plan["id"]
        assert len((await call("list_accounts"))["accounts"]) == 1

        # Use the display currency on the debit side to check the exact transfer amount.
        spending = (await call("create_account", name="Recap spending", currency="EUR", initial_amount="100"))["account"]
        savings = (await call("create_account", name="Recap savings", currency="USD", is_savings=True))["account"]
        transfer_date = datetime.fromisoformat(current["start"]) + timedelta(seconds=1)
        await call("create_transfer", source_account_id=spending["id"], destination_account_id=savings["id"],
                   date=transfer_date.isoformat(), request_id=str(uuid4()), sent="50", received="30")
        foreign = (await call("create_account", name="Recap foreign spending", currency="BYN"))["account"]
        await call("create_transfer", source_account_id=foreign["id"], destination_account_id=savings["id"],
                   date=transfer_date.isoformat(), request_id=str(uuid4()), sent="2130", received="400")
        revised = (await call("get_period_recap"))["recap"]
        assert revised["savings_in"] == revised["saved"] == "50"
        assert revised["savings_by_currency"] == {
            "EUR": {"savings_in": "50", "savings_out": "0", "saved": "50"},
            "BYN": {"savings_in": "2130", "savings_out": "0", "saved": "2130"},
        }
        assert revised["expenses"] == current["expenses"]
        assert revised["largest_expense"] == current["largest_expense"]

        card = (await call("create_account", name="Adjustment card", currency="EUR", initial_amount="309"))["account"]
        card_id = card["id"]
        args = dict(account_id=card_id, request_id=str(uuid4()), actual_balance="306", note="Bank balance")
        await reject("create_adjustment", "already matches", **{**args, "actual_balance": "309"})
        await reject("create_adjustment", "decimal places", **{**args, "actual_balance": "306.001"})
        adjusted = await call("create_adjustment", **args)
        adjustment = adjusted["operation"]
        assert adjusted["created"] and adjusted["account"]["balance"] == "306"
        assert adjustment["kind"] == "adjustment" and adjustment["amount"] == "-3"
        assert adjustment["category"] is None and adjustment["note"] == "Bank balance"
        for kind in ("adjustment", "expense"):
            assert (await call("list_operations", account_id=card_id, kind=kind))["operations"] == [adjustment]
        assert (await call("list_operations", account_id=card_id, kind="income"))["total"] == 0
        await reject("recategorize_operations", "cannot be recategorized", operation_ids=[adjustment["id"]],
                     category_id=str(uuid4()))
        conflict_status, _ = http_command(port, {"action": "create_adjustment", **args, "note": "Different"})
        assert conflict_status == 409

        increased = await call("create_adjustment", account_id=card_id, request_id=str(uuid4()), actual_balance="310")
        assert increased["operation"]["amount"] == "4" and increased["account"]["balance"] == "310"
        assert (await call("list_operations", account_id=card_id, kind="income"))["operations"] == [increased["operation"]]
        retry = await call("create_adjustment", **{**args, "actual_balance": "306.00"})
        assert not retry["created"] and retry["operation"] == adjustment and retry["account"]["balance"] == "310"
        recap_adjusted = (await call("get_period_recap"))["recap"]
        assert Decimal(recap_adjusted["expenses"]) == Decimal(revised["expenses"]) + 3
        assert Decimal(recap_adjusted["income"]) == Decimal(revised["income"]) + 4
        assert any(row["amount"] == "3" for row in recap_adjusted["spending_by_category"])

        updated = await call("update_adjustment", operation_id=adjustment["id"], actual_balance="-2")
        assert updated["operation"]["id"] == adjustment["id"] and updated["operation"]["date"] == adjustment["date"]
        assert updated["operation"]["note"] == adjustment["note"]
        assert updated["operation"]["amount"] == "-315" and updated["account"]["balance"] == "-2"
        assert (await call("create_adjustment", **args))["operation"] == updated["operation"]
        ids = [adjustment["id"], increased["operation"]["id"]]
        deletion = await call("preview_delete_operations", operation_ids=ids)
        assert (await call("delete_operations", operation_ids=ids, preview_token=deletion["preview_token"]))["deleted_operation_count"] == 2
        assert (await call("list_operations", account_id=card_id))["account"]["balance"] == "309"

        # A recorded income later today counts, while tomorrow stays outside the current recap.
        today_end = datetime.now().replace(hour=23, minute=59, second=59, microsecond=0)
        tomorrow = today_end + timedelta(seconds=1)
        baseline = Decimal((await call("get_period_recap"))["recap"]["income"])
        for date, amount in ((today_end, "5480"), (tomorrow, "200")):
            await call("create_operation", account_id=spending["id"], currency="EUR", request_id=str(uuid4()),
                       operation={"kind": "income", "amount": amount, "date": date.astimezone().isoformat()})
        status, recap_today = http_command(port, {"action": "get_period_recap"})
        assert status == 200 and Decimal(recap_today["recap"]["income"]) == baseline + 5480
        assert await call("get_period_recap") == recap_today


async def main() -> None:
    with fixture() as port:
        await wait_for_fixture(port, allow_delete=False)
        request = {"action": "list_accounts"}
        assert http_command(port, request, token=None)[0] == 401
        assert http_command(port, request, token="b" * 64)[0] == 401
        assert http_command(port, request, Host="attacker.example")[0] == 403
        assert http_command(port, request, Origin="https://attacker.example")[0] == 403
        status, data = http_command(port, request)
        assert status == 200
        account_id = data["accounts"][0]["id"]
        status, preview = http_command(port, {"action": "preview_delete_account", "account_id": account_id})
        assert status == 200
        assert http_command(port, {
            "action": "delete_account", "account_id": account_id, "preview_token": preview["preview_token"],
        })[0] == 403

        for action in ("delete_operations", "delete_plan", "resolve_operation_conflict"):
            assert http_command(port, {"action": action})[0] == 403

    with fixture(allow_delete=True) as port:
        await wait_for_fixture(port, allow_delete=True)
        await exercise(port)
    with fixture(allow_delete=True, conflict=True) as port:
        await wait_for_fixture(port, allow_delete=True)
        async with client(port) as mcp:
            result = await mcp.call_tool("list_operation_conflicts", {})
            conflict, = result.data["conflicts"]
            assert conflict["can_resolve"] and len(conflict["versions"]) == 2
            version = next(row for row in conflict["versions"] if row["amount"] == 4)
            assert version["balances"][0]["before"] == 15
            assert version["balances"][0]["after"] == 21
            args = dict(operation_id=conflict["id"], version_id=version["id"], preview_token=version["token"])
            stale = await mcp.call_tool("resolve_operation_conflict", {**args, "preview_token": "0" * 64}, raise_on_error=False)
            assert stale.is_error
            assert (await mcp.call_tool("resolve_operation_conflict", args)).data["removed_copy_count"] == 1
            assert (await mcp.call_tool("list_operation_conflicts", {})).data["conflicts"] == []
            accounts = (await mcp.call_tool("list_accounts", {})).data["accounts"]
            assert len(accounts) == 1 and accounts[0]["balance"] == "21"
            assert (await mcp.call_tool("resolve_operation_conflict", args, raise_on_error=False)).is_error
    print("Montra local HTTP and MCP smoke test passed.")


if __name__ == "__main__":
    asyncio.run(main())
