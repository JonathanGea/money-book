"""Read-only API verification for authenticated synthetic simulation instances."""
import argparse
from datetime import date, timedelta
from decimal import Decimal
import json
from pathlib import Path
import urllib.parse
import urllib.request
import urllib.error

D = Decimal
parser = argparse.ArgumentParser()
parser.add_argument("config", type=Path)
parser.add_argument("token", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("ports", type=int, nargs="+")
args = parser.parse_args()
config = json.loads(args.config.read_text())
token = args.token.read_text().strip()

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *unused):
        return None

class Preview:
    def __init__(self, port):
        self.origin = f"http://127.0.0.1:{port}"
        self.opener = urllib.request.build_opener(NoRedirect())
        assert self.request("/api/health", 401).get("error")
        assert self.request("/", 302, decode=False).headers["Location"] == "/login"
        payload = urllib.parse.urlencode({"token": token}).encode()
        login = self.request("/login", 303, data=payload, decode=False)
        cookie = login.headers["Set-Cookie"]
        assert all(flag in cookie for flag in ("Secure", "HttpOnly", "SameSite=Strict"))
        self.cookie = cookie.split(";", 1)[0]
        self.cutoff = self.request("/api/health")["asOf"]
        self.request("/api/transactions", 403, data=b"{}", content_type="application/json")

    def request(self, path, status=200, data=None, decode=True, content_type=None):
        headers = {"Cookie": self.cookie} if hasattr(self, "cookie") else {}
        if content_type:
            headers["Content-Type"] = content_type
        request = urllib.request.Request(self.origin + path, data=data, headers=headers)
        try:
            response = self.opener.open(request, timeout=45)
        except urllib.error.HTTPError as error:
            response = error
        assert response.code == status, (path, status, response.code)
        return json.load(response) if decode else response

    def get(self, endpoint, **query):
        return self.request("/api/" + endpoint + ("?" + urllib.parse.urlencode(query) if query else ""))

def monthly_forecast(points):
    balance = D(points[0]["balance"])
    result = {}
    for point in points:
        day = point["day"]
        amount = D(point["movement"])
        assert D(point["balance"]) == balance + amount, (day, balance, amount)
        month = day[:7]
        record = result.setdefault(month, {"opening": balance, "closing": balance, "low": None})
        balance += amount
        record["closing"] = balance
        if record["low"] is None or balance < record["low"]:
            record["low"] = balance
            record["lowDate"] = day
    assert [p["day"] for p in points if p["is_lowest"]] == [
        min(points, key=lambda p: (D(p["balance"]), p["day"]))["day"]
    ]
    return result

def verify_preview(preview):
    cutoff = preview.cutoff
    overview = preview.get("overview")
    wealth = preview.get("wealth")
    assert overview["today"] == cutoff and overview["wealth"] == wealth
    assert preview.get("transactions", **{"from": "2028-01-01"}) == []
    rows = []
    offset = 0
    while True:
        page = preview.get("transactions", offset=offset)
        rows.extend(page[:50])
        if len(page) <= 50:
            break
        offset += 50
    assert rows and all(tx["day"] <= cutoff for tx in rows)
    assert len({tx["id"] for tx in rows}) == len(rows)
    liquid = sum(D(a["balance"]) for a in overview["accounts"] if a["kind"] in ("bank", "wallet", "cash"))
    debt = -sum(min(D(0), D(a["balance"])) for a in overview["accounts"] if a["kind"] == "credit")
    cash_report = wealth["cash"]
    assert sum(D(o["amount"]) for o in cash_report["obligations"] if o["ref"].startswith("card")) <= debt
    assert D(cash_report["spendable"]) == max(D(0), liquid-D(cash_report["earmarkedLiquid"])-D(cash_report["requiredReserve"]))
    portfolio = wealth["portfolio"]
    worth = wealth["netWorth"]
    assert D(worth["conservative"]) == liquid + D(portfolio["currentValue"] or 0) + D(portfolio["unsettledProceeds"]) - D(worth["liabilities"])
    assert D(worth["nominal"])-D(worth["conservative"]) == D(worth["atRisk"])
    assert D(wealth["protectedFunds"]["readyNow"]) == sum(D(g["readyNow"]) for g in wealth["goals"] if not g["archived"])
    assert all(D(a["balance"]) >= 0 for a in overview["accounts"] if a["kind"] in ("bank", "wallet", "cash"))
    if cutoff == config["firstMonth"] + "-31":
        assert liquid == D(config["closingCash"])
        assert debt == D(config["closingDebt"])
    managed_sales = {str(s["trade"]) for s in wealth["settlements"]}
    monthly = {}
    reconstructed_cash = D(config["closingCash"])
    reconstructed_debt = D(config["closingDebt"])
    liquid_ids = {a["id"] for a in overview["accounts"] if a["kind"] in ("bank", "wallet", "cash")}
    card_ids = {a["id"] for a in overview["accounts"] if a["kind"] == "credit"}
    months = sorted(set(tx["day"][:7] for tx in rows))
    for month in months:
        scoped = [tx for tx in rows if tx["day"].startswith(month)]
        report = preview.get("overview", month=month)
        spending = sum(D(tx["spending"]) for tx in scoped)
        income = sum(D(tx["earnings"]) for tx in scoped)
        pools = {}
        for tx in scoped:
            details = tx["details"]
            if tx["plan"] or details.get("scope", "Monthly") != "Monthly":
                continue
            key = "MEAL" if tx["category"] == "FDLY" else (details.get("pool") or tx["category"])
            pools[key] = pools.get(key, D(0)) + D(tx["spending"])
        budget_rows = report["budgets"]
        mismatches = {b["category"]: {"expected": pools.get(b["category"], D(0)), "actual": b["spent"]}
                      for b in budget_rows if D(b["spent"]) != pools.get(b["category"], D(0))}
        assert not mismatches, (cutoff, month, mismatches)
        def movement(accounts):
            return sum(D(tx["amount"])*((tx["debit"] in accounts)-(tx["credit"] in accounts)) for tx in scoped if str(tx["id"]) not in managed_sales)
        if month == config["firstMonth"]:
            opening_cash = reconstructed_cash - movement(liquid_ids)
            opening_debt = reconstructed_debt + movement(card_ids)
        else:
            opening_cash, opening_debt = reconstructed_cash, reconstructed_debt
            reconstructed_cash += movement(liquid_ids)
            reconstructed_debt -= movement(card_ids)
        monthly[month] = {
            "openingCash": opening_cash, "closingCash": reconstructed_cash,
            "openingDebt": opening_debt, "closingDebt": reconstructed_debt,
            "closingNetCash": reconstructed_cash-reconstructed_debt,
            "journalCount": len(scoped), "income": income, "spending": spending,
            "budgetPools": budget_rows, "subcategories": report["subcategoryShare"]
        }
    assert reconstructed_cash == liquid, (cutoff, reconstructed_cash, liquid)
    assert reconstructed_debt == debt, (cutoff, reconstructed_debt, debt)
    first = config["firstMonth"] + "-01"
    result = {
        "cutoff": cutoff, "cash": liquid, "debt": debt, "netCash": liquid-debt,
        "periods": monthly, "wealth": wealth, "annual": overview["annualCaps"],
        "wealthChange": preview.get("insights/wealth-change", start=first, end=cutoff),
        "receivables": overview["receivables"], "receipts": preview.get("split-receipts"),
        "balanceCheck": preview.get("reconciliation/bank"),
        "goalPlan": preview.get("goals/plan"), "forecasts": {}
    }
    year = config["lastMonth"][:4]
    generated = overview["generatedForecast"]
    manual = [row for row in overview["forecast"] if not row["settlement_valid"]]
    horizon = year + "-12-31"
    for extra in ("false", "true"):
        points = preview.get("forecast-balance", year=year, extra=extra)
        assert D(points[0]["balance"]) == liquid
        expected_flows = {cutoff: D(0)}
        for row in generated + manual:
            day = row["day"]
            if not cutoff < day <= horizon or (row["optional"] and extra == "false"):
                continue
            expected_flows[day] = expected_flows.get(day, D(0)) + D(row["amount"])
        assert {p["day"]: D(p["movement"]) for p in points} == expected_flows
        result["forecasts"][extra] = monthly_forecast(points)
    if cutoff == config["firstMonth"] + "-31":
        assert sum((r[4] * (30 if r[3] == "daily" else 1)) for r in config["rules"]) == sum(
            D(row["amount"]) for row in overview["budgets"]
        ) - sum(r[4] for r in config["rules"] if r[3] == "daily")
        shifts = {cutoff: D(0)}
        for item in generated + manual:
            day, amount = item["day"], D(item["amount"])
            ref = item.get("ref", "")
            if item["optional"] or day <= cutoff:
                continue
            if ref.startswith("salary:"):
                day = (date.fromisoformat(day) + timedelta(days=7)).isoformat()
            if ref.startswith("routine-day:") or (ref.startswith("routine:") and ref.endswith(":flexible")):
                amount *= D("1.10")
            if day <= horizon:
                shifts[day] = shifts.get(day, D(0)) + amount
        running = liquid
        stress_points = []
        for day, movement in sorted(shifts.items()):
            running += movement
            stress_points.append({"day":day, "balance":running, "movement":movement})
        low = min(stress_points, key=lambda p: (p["balance"], p["day"]))
        low["is_lowest"] = True
        for point in stress_points:
            point.setdefault("is_lowest", False)
        result["stressEstimate"] = monthly_forecast(stress_points)
        dec = config["lastMonth"]
        assert result["forecasts"]["true"][dec]["closing"] - result["forecasts"]["false"][dec]["closing"] == sum(t[2] for t in config["optional"])
    optional_posted = {tx["note"]: D(tx["amount"]) for tx in rows if tx["category"] == "extra"}
    for day, name, amount in config["optional"]:
        assert sum(1 for tx in rows if tx["category"] == "extra" and tx["note"] == name) == int(day <= cutoff)
        if day <= cutoff:
            assert optional_posted[name] == D(amount)
    if cutoff.startswith(config["firstMonth"]):
        holding_rows = [h for h in wealth["holdings"] if h["account"] in ("asset-a","asset-b")]
        assert len(holding_rows) == 2
        assert sum(D(h["remainingBasis"]) for h in holding_rows) == sum(D(t[0]) for t in config["portfolio"])
        assert sum(D(h["currentValue"]) for h in holding_rows) == sum(D(t[1]) for t in config["portfolio"])
    print(cutoff, len(rows), "journals checked across", len(months), "months", flush=True)
    return result

audits = [verify_preview(Preview(port)) for port in args.ports]
args.output.write_text(json.dumps(audits, default=str, indent=2) + "\n")
