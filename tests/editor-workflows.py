"""Browser write acceptance on a disposable synthetic database only."""
import re
import os
from time import time_ns
from playwright.sync_api import expect, sync_playwright

url = os.getenv("MONEYBOOK_TEST_URL", "http://127.0.0.1:3002")
token = str(time_ns())[-7:]
category = f"Household materials and scheduled maintenance {token}"
account = f"Dedicated emergency and household maintenance wallet {token}"

def choose(scope, label, value):
    scope.get_by_role("combobox", name=re.compile("^" + re.escape(label) + " ")).click()
    scope.locator(".choice-popover:popover-open").locator(f'[data-value="{value}"]').click()

def navigate(page, route):
    page.goto(url + "/#" + route.replace(" ", "%20"))
    expect(page.get_by_role("heading", name=route, exact=True)).to_be_visible()

def save(editor, request, page):
    with page.expect_response(f"**/api/{request}") as response:
        editor.get_by_role("button", name="Save", exact=True).click()
    assert response.value.ok and not response.value.json().get("error"), response.value.text()
    expect(editor).not_to_be_visible()

with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path="/usr/bin/chromium")
    page = browser.new_page(viewport={"width": 390, "height": 760}, has_touch=True, reduced_motion="reduce")
    assert page.request.get(url + "/api/health").json()["demo"] is True

    navigate(page, "Settings")
    page.get_by_role("button", name="Add category").click()
    editor = page.get_by_role("dialog", name="Category", exact=True)
    editor.get_by_label("Name", exact=True).fill(category)
    choose(editor, "Parent category", "care")
    from datetime import date, timedelta
    today = date.fromisoformat(page.request.get(url + "/api/overview").json()["today"])
    yesterday = today - timedelta(days=1)
    editor.get_by_role("button", name="Effective date").click()
    if yesterday.month != today.month:
        page.get_by_role("button", name="Previous calendar month").click()
    page.get_by_role("button", name=yesterday.isoformat(), exact=True).click()
    save(editor, "categories", page)
    row = page.locator(".activity").filter(has_text=category)
    row.get_by_role("button", name="Edit").click()
    editor.get_by_label("Name", exact=True).fill(category + " updated")
    save(editor, "categories", page)

    navigate(page, "Monthly Budget")
    page.get_by_role("button", name="New budget version").click()
    editor = page.get_by_role("region", name="Budget version", exact=True)
    editor.get_by_role("button", name="Effective date").click()
    page.get_by_role("button", name="Today", exact=True).click()
    category_id = next(c["id"] for c in page.request.get(url + "/api/overview").json()["categories"] if c["name"] == category + " updated")
    choose(editor, "Category", category_id)
    editor.get_by_label("Amount (IDR)", exact=True).fill("35000.25")
    editor.get_by_role("radio", name="Fixed bill", exact=False).check()
    save(editor, "budgets", page)

    navigate(page, "Accounts")
    page.get_by_role("button", name="Add account").click()
    editor = page.get_by_role("dialog", name="Account", exact=True)
    editor.get_by_label("Name", exact=True).fill(account)
    choose(editor, "Account type", "wallet")
    save(editor, "accounts", page)
    page.get_by_role("button", name="Opening balance", exact=True).click()
    editor = page.get_by_role("dialog", name="Opening balance", exact=True)
    account_id = next(a["id"] for a in page.request.get(url + "/api/overview").json()["accounts"] if a["name"] == account)
    choose(editor, "Account", account_id)
    editor.get_by_label("Opening balance (debt as negative)", exact=True).fill("123456789012.34")
    save(editor, "openings", page)
    expect(page.get_by_text("Rp 123.456.789.012,34", exact=True)).to_be_visible()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.get_by_role("button", name="Add snapshot").click()
    editor = page.get_by_role("dialog", name="Balance snapshot", exact=True)
    choose(editor, "Account", account_id)
    editor.get_by_label("Reported balance (debt as negative)", exact=True).fill("123456789012.23")
    save(editor, "snapshots", page)
    expect(page.locator(".account-main").filter(has_text="Rp -0,11")).to_be_visible()

    navigate(page, "Events")
    page.get_by_role("button", name="Add event").click()
    editor = page.get_by_role("region", name="Plan", exact=True)
    editor.get_by_label("Name", exact=True).fill(f"Weekend planning test {token}")
    editor.get_by_label("Budget (IDR)", exact=True).fill("999900.12")
    editor.get_by_label("Pause daily budgets during event").check()
    save(editor, "plans", page)

    navigate(page, "Wealth")
    page.get_by_role("button", name="Add slot").click()
    editor = page.get_by_role("dialog", name="Savings Circle slot", exact=True)
    editor.get_by_label("Slot name", exact=True).fill(f"Savings slot {token}")
    editor.get_by_label("Payout right (IDR)", exact=True).fill("950000")
    save(editor, "arisan-slots", page)

    navigate(page, "Forecast")
    page.get_by_role("button", name="Add schedule").click()
    editor = page.get_by_role("dialog", name="Forecast item", exact=True)
    editor.get_by_label("Description").fill(f"Scheduled workflow test {token}")
    editor.get_by_label("Amount (negative for outflow)", exact=True).fill("-99997.28")
    editor.get_by_role("button", name="Find matching transaction").click()
    expect(editor.get_by_text("No matching cash transactions")).to_be_visible()
    save(editor, "forecast", page)

    print("Mobile write workflows passed: category create/edit, budget version, account, opening balance, snapshot, events, savings slot, forecast and large exact IDR")
