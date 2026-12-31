"""Follow-up acceptance. Set MONEYBOOK_TEST_URL to a disposable demo instance."""
import os
import re
from decimal import Decimal
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

URL = os.getenv("MONEYBOOK_TEST_URL", "http://127.0.0.1:3014")
ART = Path(os.getenv("MONEYBOOK_ARTIFACTS", "artifacts/pocket-jade-review"))
ART.mkdir(parents=True, exist_ok=True)


def api(page, path, payload=None):
    endpoint = URL + "/api/" + path
    request = page.request.get(endpoint) if payload is None else page.request.post(endpoint, data=payload)
    assert request.ok, (path, request.text())
    value = request.json()
    assert not isinstance(value, dict) or not value.get("error"), value
    return value


def visit(page, title):
    page.goto(URL + "/#" + title.replace(" ", "%20"))
    expect(page.get_by_role("heading", name=title, exact=True)).to_be_visible()


def pick_icon(editor, label, title):
    chooser = editor.locator(".icon-picker")
    expect(chooser.locator("summary")).to_contain_text(label)
    chooser.locator("summary").click()
    choice = chooser.get_by_role("button", name=title + " icon", exact=True)
    choice.click()
    expect(choice).to_have_attribute("aria-pressed", "true")
    return chooser


def drawer(page, name, picker, title):
    row = page.locator(".activity").filter(has_text=name)
    row.get_by_role("button", name="Edit", exact=True).click()
    editor = page.get_by_role("dialog", name="Account", exact=True)
    pick_icon(editor, picker, title)
    return editor


def save(page, editor, path):
    with page.expect_response(lambda r: r.url.endswith("/api/" + path) and r.request.method == "POST") as response:
        editor.get_by_role("button", name="Save", exact=True).click()
    assert response.value.ok, response.value.text()
    expect(editor).not_to_be_visible()


def money(value):
    return "Rp " + f"{Decimal(value):,.0f}".replace(",", ".")


def verify_currency(panel, label, value):
    row = panel.locator("dl div").filter(has=panel.page.get_by_text(label, exact=True))
    expect(row.locator("dd")).to_have_text(value)


with sync_playwright() as playwright:
    chrome = playwright.chromium.launch(executable_path="/usr/bin/chromium")
    context = chrome.new_context(viewport={"width": 390, "height": 760}, has_touch=True, reduced_motion="no-preference")
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    assert api(page, "health")["demo"]
    context.tracing.start(screenshots=True, snapshots=True, sources=False)

    delayed = []
    page.route("**/api/overview?month=*", lambda route: delayed.append(route))
    page.goto(URL, wait_until="domcontentloaded")
    expect(page.get_by_role("status").filter(has_text="Loading Moneybook")).to_be_visible()
    expect(page.locator(".loading-nata")).to_have_css("opacity", "1")
    assert page.locator(".loading-nata img").evaluate("img => img.complete && img.naturalWidth > 0")
    page.screenshot(path=ART/"nata-loading-390.png", animations="disabled")
    delayed[0].fulfill(status=503, json={"error": "Report temporarily unavailable"})
    alert = page.get_by_role("alert").filter(has_text="Report temporarily unavailable")
    expect(alert.locator('img[src$="worry.webp"]')).to_be_visible()
    page.screenshot(path=ART/"nata-error-390.png", animations="disabled")
    page.unroute("**/api/overview?month=*")
    page.get_by_role("button", name="Retry", exact=True).click()
    expect(page.get_by_role("heading", name="Safe to spend")).to_be_visible()
    expect(alert).not_to_be_visible()

    more = page.locator(".bottom-nav button").filter(has_text=re.compile("^More$"))
    more.tap()
    sheet = page.get_by_role("dialog", name="More destinations")
    expect(sheet).to_be_visible()
    expect(more).to_have_attribute("aria-expanded", "true")
    assert page.evaluate("document.body.style.position") == "fixed"
    assert sheet.evaluate("el => getComputedStyle(el).transitionDuration") != "0s"
    page.keyboard.press("Escape")
    expect(sheet).not_to_be_visible()
    expect(more).to_be_focused()
    assert page.evaluate("document.body.style.position") != "fixed"
    more.tap()
    sheet.get_by_role("button", name="Accounts", exact=True).tap()
    expect(more).to_have_attribute("aria-current", "location")
    expect(page.get_by_text("Family Savings Circle", exact=True)).to_be_visible()

    baseline = api(page, "overview")
    bank = next(a for a in baseline["accounts"] if a["id"] == "bank")
    account = drawer(page, bank["name"], "Account icon", "Cash")
    account.get_by_role("button", name="Cash icon", exact=True).scroll_into_view_if_needed()
    page.screenshot(path=ART/"account-icon-picker-390.png", animations="disabled")
    save(page, account, "accounts")
    page.reload()
    expect(page.locator(".activity").filter(has_text=bank["name"]).locator('[data-icon="cash"]')).to_be_visible()
    page.get_by_role("button", name="Quick add", exact=True).tap()
    entry = page.get_by_role("dialog", name="Transaction")
    from_account=entry.get_by_role("combobox", name="From account BCA Bank", exact=True)
    expect(from_account.locator('[data-icon="cash"]')).to_be_visible()
    from_account.click()
    expect(entry.get_by_role("option", name="BCA Bank", exact=True).locator('[data-icon="cash"]')).to_be_visible()
    page.keyboard.press("Escape")
    page.keyboard.press("Escape")
    changed = next(a for a in api(page, "overview")["accounts"] if a["id"] == "bank")
    assert changed["icon_key"] == "cash" and changed["balance"] == bank["balance"]
    invalid = page.request.post(URL + "/api/accounts", data={**changed,"icon_key":"untrusted-external-mark"})
    assert invalid.status == 400
    assert next(a for a in api(page,"overview")["accounts"] if a["id"]=="bank")["icon_key"] == "cash"
    detour = page.locator(".activity").filter(has_text=bank["name"])
    detour.get_by_role("button", name="Edit", exact=True).click()
    account = page.get_by_role("dialog", name="Account", exact=True)
    account.locator(".icon-picker summary").click()
    account.get_by_role("button", name="Use default", exact=True).click()
    save(page, account, "accounts")
    expect(detour.locator('[data-icon="bank"]')).to_be_visible()

    for route, name, key, label in (
        ("Events", "Weekend retreat", "airplane", "Travel"),
        ("Annual Budget", "Annual insurance", "health", "Health"),
    ):
        visit(page, route)
        row = page.locator(".activity").filter(has_text=name)
        row.get_by_role("button", name="Edit", exact=True).click()
        editor = page.get_by_role("region", name="Plan", exact=True)
        pick_icon(editor, "Purpose icon", label)
        if route == "Events":
            editor.get_by_role("button", name="Travel icon", exact=True).scroll_into_view_if_needed()
            page.screenshot(path=ART/"event-purpose-picker-390.png", animations="disabled")
        save(page, editor, "plans")
        visit(page, route)
        page.reload()
        expect(row.locator(f'[data-icon="{key}"]')).to_be_visible()

    visit(page, "Wealth")
    expect(more).to_have_attribute("aria-current", "location")
    holding = drawer(page, "Investment Portfolio", "Asset icon", "Funds")
    holding.get_by_role("button", name="Funds icon", exact=True).scroll_into_view_if_needed()
    page.screenshot(path=ART/"wealth-asset-picker-390.png", animations="disabled")
    save(page, holding, "accounts")
    page.reload()
    expect(page.locator(".activity").filter(has_text="Investment Portfolio").locator('[data-icon="fund"]')).to_be_visible()
    holding_panel = page.locator(".holding").filter(has_text="Investment Portfolio")
    expect(holding_panel.locator(".holding-details summary")).to_have_accessible_name("Investment Portfolio position details")
    today = baseline["today"]
    api(page, "accounts", {"id": "qa-broker", "name": "Broker cash", "kind": "wallet", "broker_for": "portfolio"})
    api(page, "transactions", {"ref":"qa-broker-deposit","kind":"transfer","date":today,"from":"bank","to":"qa-broker","amount":"300000","note":"Broker top-up"})
    api(page, "transactions", {"ref":"qa-portfolio-sale","kind":"investment_sell","date":today,"from":"portfolio","to":"qa-broker","amount":"1650000","cost_basis":"1200000","units":"12","note":"Partial sale"})
    api(page, "valuations", {"account":"portfolio","date":today,"value":"12450000","units":"100","verified":True})
    page.reload()
    details = page.locator(".holding-details").first
    details.locator("summary").tap()
    expect(holding_panel.locator('[data-icon="fund"]')).to_be_visible()
    verify_currency(details, "Market value", "Rp 12.450.000")
    verify_currency(details, "Remaining cost basis", "Rp 10.000.000")
    verify_currency(details, "Realized gain or loss", "Rp 450.000")
    verify_currency(details, "Unrealized gain or loss", "Rp 2.450.000")
    verify_currency(details, "Linked broker cash", "Rp 1.950.000")
    verify_currency(details, "Valuation date", today + " · Verified")
    details.locator("summary").scroll_into_view_if_needed()
    page.screenshot(path=ART/"wealth-populated-390.png", animations="disabled")

    visit(page, "Monthly Budget")
    budget = page.get_by_role("region", name="Monthly budget totals")
    actual = api(page, "overview")["budgets"]
    spent = sum(Decimal(b["spent"]) for b in actual)
    total = sum(Decimal(b["amount"]) for b in actual)
    verify_currency(budget, "Spent", money(spent))
    verify_currency(budget, "Budget", money(total))
    verify_currency(budget, "Remaining", money(total-spent))
    expect(page.get_by_role("progressbar", name="Total routine budget used")).to_be_visible()
    page.screenshot(path=ART/"monthly-budget-totals-390.png", animations="disabled")
    month = api(page, "overview")["selected"]
    api(page, "plans", {"name": "QA event allowance pause", "kind": "event",
        "starts": month + "-21", "ends": month + "-24", "budget": "0", "pause_daily": True})
    rows = {item["category"]: item for item in api(page, "overview")["budgets"]}
    coffee = rows["coffee"]
    over_pace = (Decimal(coffee["accrued"]) + Decimal(coffee["amount"])) / 2 - Decimal(coffee["spent"])
    meals = rows["meals"]
    overspend = Decimal(meals["amount"]) + 25000 - Decimal(meals["spent"])
    assert over_pace > 0
    for category_id,value in (("coffee",over_pace),("meals",overspend)):
        api(page, "transactions", {"ref":"design-budget-"+category_id,"kind":"expense",
            "date":today,"from":"bank","amount":format(value,"f"),"category":category_id,"note":"QA budget status"})
    page.reload()
    coffee_row=page.locator(".budget-row").filter(has_text="Coffee")
    meals_row=page.locator(".budget-row").filter(has_text="Meals")
    expect(coffee_row.get_by_text("Over pace",exact=False)).to_be_visible()
    expect(meals_row.get_by_text("Overspent",exact=False)).to_be_visible()
    expect(coffee_row.get_by_role("progressbar")).to_have_attribute("aria-valuetext",re.compile("planned allowance"))
    expect(coffee_row.locator(".budget-meter i")).to_be_visible()
    page.screenshot(path=ART/"monthly-budget-states-390.png", animations="disabled")

    period = page.get_by_role("button", name="Period", exact=True)
    period.click()
    calendar = page.get_by_role("dialog", name="Choose period")
    expect(calendar).to_be_visible()
    page.keyboard.press("Escape")
    expect(period).to_be_focused()

    page.get_by_role("button", name="Quick add", exact=True).tap()
    editor = page.get_by_role("dialog", name="Transaction")
    trigger = editor.get_by_role("combobox", name="From account BCA Bank", exact=True)
    geometry = editor.evaluate("""el => {
      const groups = [...el.querySelector('form').children].filter(node=>node.matches('label,.choice-field,.picker-field'));
      const date = groups.find(node => node.matches('.picker-field'));
      const amount = groups.find(node => node.querySelector('input[inputmode=decimal]'));
      const from = groups.find(node => node.matches('.choice-field') && node.textContent.includes('From account'));
      const gap = (before,after) => Math.round(after.getBoundingClientRect().top-before.getBoundingClientRect().bottom);
      return [gap(date,groups[groups.indexOf(date)+1]),gap(amount,from),
       getComputedStyle(date).rowGap,getComputedStyle(from).rowGap];
    }""")
    assert geometry == [14,14,"7px","7px"], geometry
    page.screenshot(path=ART/"quick-entry-spacing-390.png", animations="disabled")
    page.keyboard.press("Escape")

    visit(page, "Split receipt")
    for label,value in [("Merchant","Receipt review"),("Subtotal (IDR)","150000"),("Total printed (IDR)","150000"),("Person 1","QA participant")]:
        page.get_by_label(label, exact=True).fill(value)
    category = page.get_by_role("combobox", name=re.compile("^Expense category "))
    category.click()
    page.locator('.choice-popover:popover-open [data-value="meals"]').click()
    page.get_by_role("button", name="Record split receipt", exact=True).click()
    expect(page.get_by_role("status").filter(has_text="Split receipt recorded").locator('img[src$="celebrate.webp"]')).to_be_visible()
    page.screenshot(path=ART/"nata-success-390.png", animations="disabled")
    assert not errors, errors
    context.tracing.stop(path=ART/"moneybook-picker-motion-trace.zip")
    print("Mobile loading/error/retry/success Nata, More and scroll lock, persisted account/asset/event/annual icons, exact portfolio, budget totals and form spacing passed")
