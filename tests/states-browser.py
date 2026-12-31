"""Read-only browser checks with intercepted API responses."""
import os
from playwright.sync_api import expect, sync_playwright

URL = os.getenv("MONEYBOOK_TEST_URL", "http://127.0.0.1:3000")
with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path="/usr/bin/chromium")
    page = browser.new_page(viewport={"width": 390, "height": 415}, has_touch=True, reduced_motion="reduce")
    page.goto(URL + "/#Transactions")
    expect(page.locator(".transaction-title").first).to_be_visible()

    def unavailable(route):
        route.fulfill(status=503, json={"error": "Journal service unavailable"})

    page.route("**/api/transactions?*", unavailable)
    page.get_by_role("searchbox", name="Search").fill("network test")
    expect(page.get_by_role("alert")).to_have_text("Journal service unavailable")
    expect(page.locator(".transaction-title")).to_have_count(0)
    page.unroute("**/api/transactions?*", unavailable)

    def no_transactions(route):
        route.fulfill(json=[])

    page.route("**/api/transactions?*", no_transactions)
    page.get_by_role("button", name="Retry transactions").click()
    expect(page.get_by_text("No transactions found")).to_be_visible()
    page.unroute("**/api/transactions?*", no_transactions)

    page.get_by_role("button", name="Quick add", exact=True).click()
    editor = page.get_by_role("dialog", name="Transaction", exact=True)
    expect(editor.get_by_role("heading", name="Quick entry")).to_be_visible()
    editor.get_by_label("Amount (IDR)").fill("1250.23")
    editor.get_by_role("button", name="Save transaction").click()
    expect(editor.get_by_role("alert")).to_have_text("Choose a category")
    expect(editor.get_by_label("Amount (IDR)")).to_have_value("1250.23")
    page.set_viewport_size({"width": 768, "height": 510})
    expect(editor.get_by_role("button", name="Save transaction")).to_be_visible()
    page.keyboard.press("Escape")
    expect(editor).not_to_be_visible()

    page.goto(URL)
    page.get_by_role("button", name="Period", exact=True).click()
    picker = page.get_by_role("dialog", name="Choose period")
    picker.get_by_role("button", name="Choose year").click()
    year = picker.get_by_role("button", name="2018", exact=True)
    for _ in range(5):
        if year.count():
            break
        picker.get_by_role("button", name="Earlier years").click()
    year.click()
    picker.get_by_role("button", name="Jan", exact=True).click()
    expect(page.get_by_text("No budget history", exact=True)).to_be_visible()
    expect(page.get_by_text("Current cash balance", exact=True)).to_be_visible()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    print("Feed outage and retry, empty feed, form error and retained draft, short-height resize, historical budget empty state passed")
