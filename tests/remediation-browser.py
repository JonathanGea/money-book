"""Run against a disposable synthetic Moneybook server."""
import asyncio
import os
from pathlib import Path

from playwright.async_api import async_playwright, expect

URL = os.getenv("MONEYBOOK_TEST_URL", "http://127.0.0.1:3001")
OUTPUT = Path(os.getenv("MONEYBOOK_ARTIFACTS", "artifacts/remediation"))
ROUTES = ("Overview", "Dashboard", "Transactions", "Accounts", "Receivables", "Monthly Budget",
          "Annual Budget", "Events", "Wealth", "Forecast", "Settings", "Guide", "More", "Split receipt")


async def pick(page, label, value):
    await page.locator(".choice-field").filter(has=page.get_by_text(label, exact=True)).get_by_role("combobox").click()
    await page.locator(".choice-popover:popover-open").get_by_role("option").and_(page.locator(f'[data-value="{value}"]')).click()


async def report_race(page):
    await page.goto(URL)
    held = asyncio.Event()
    release = asyncio.Event()

    async def delay(route):
        response = await route.fetch()
        held.set()
        await release.wait()
        await route.fulfill(response=response)

    await page.route("**/api/overview?month=2026-11", delay)
    period = page.get_by_role("button", name="Period", exact=True)
    await expect(period).to_have_attribute("data-value", "2026-12")
    prev = page.get_by_role("button", name="Previous month", exact=True)
    await prev.click()
    await asyncio.wait_for(held.wait(), timeout=10)
    await expect(page.get_by_text("Loading selected period…")).to_be_visible()
    async with page.expect_response("**/api/overview?month=2026-10"):
        await prev.click()
    await expect(page.get_by_role("heading", name="Safe to spend")).to_be_visible()
    async with page.expect_response("**/api/overview?month=2026-11") as late:
        release.set()
    await (await late.value).body()
    await page.evaluate("new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")
    await expect(period).to_have_attribute("data-value", "2026-10")
    await expect(page.get_by_text("Loading selected period…")).not_to_be_visible()


async def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    async with async_playwright() as playwright:
        browser = await playwright.chromium.launch(executable_path="/usr/bin/chromium")
        for width, height in ((320, 700), (360, 760), (390, 760), (412, 760), (768, 650), (1024, 650), (1440, 900)):
            page = await browser.new_page(viewport={"width": width, "height": height}, has_touch=width <= 1024,
                                          reduced_motion="reduce" if width in (320, 768) else "no-preference")
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            for screen in ROUTES:
                response = await page.goto(URL + "/#" + screen.replace(" ", "%20"))
                assert response is None or response.status == 200
                await expect(page.get_by_role("heading", name=screen, exact=True)).to_be_visible()
                if screen=="Split receipt":
                    await expect(page.get_by_role("heading", name="Split a receipt", exact=True)).to_be_visible()
                await page.locator(".route-content > :not(.title-row)").first.wait_for()
                assert await page.locator("select,input[type=month],input[type=date]").count() == 0, screen
                assert await page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (width, screen)
                if screen in ("Overview", "Dashboard") and width in (390, 768, 1440):
                    await page.screenshot(path=OUTPUT / f"{screen.lower()}-{width}.png", animations="disabled")

            await page.goto(URL + "/#Monthly%20Budget")
            await page.get_by_role("button", name="New budget version").click()
            editor = page.get_by_role("region", name="Budget version", exact=True)
            await expect(editor).to_be_visible()
            await expect(page.locator("dialog[open]")).to_have_count(0)
            await editor.get_by_role("radio", name="Fixed bill", exact=False).check()
            await expect(editor.get_by_role("radio", name="Fixed bill", exact=False)).to_be_checked()
            await pick(page, "Category", "meals")
            await editor.get_by_role("button", name="Effective date", exact=True).click()
            await expect(page.get_by_role("dialog", name="Choose effective date")).to_be_visible()
            await page.keyboard.press("Escape")
            await expect(editor.get_by_role("button", name="Effective date", exact=True)).to_be_focused()
            if width in (390, 1024):
                await editor.scroll_into_view_if_needed()
                await page.screenshot(path=OUTPUT / f"budget-method-{width}.png", animations="disabled")
            await editor.get_by_role("button", name="Close", exact=True).click()

            await page.goto(URL)
            await page.evaluate("window.scrollTo(0,520)")
            original_scroll = await page.evaluate("scrollY")
            trigger = page.get_by_role("button", name="Quick add" if width <= 620 else "Quick entry", exact=True)
            await trigger.click()
            drawer = page.get_by_role("dialog", name="Transaction", exact=True)
            await expect(drawer).to_be_visible()
            assert await page.evaluate("document.body.style.position") == "fixed"
            await page.mouse.move(1, 10)
            await page.mouse.wheel(0, 520)
            assert await page.evaluate("scrollY") == 0
            if width in (360, 390):
                cdp = await page.context.new_cdp_session(page)
                for ty, y in (("touchStart", 200), ("touchMove", 145), ("touchEnd", 0)):
                    await cdp.send("Input.dispatchTouchEvent", {"type": ty, "touchPoints": [{"x": 5, "y": y}] if y else []})
                assert await page.evaluate("scrollY") == 0
            for _ in range(11):
                await page.keyboard.press("Tab")
                assert await page.evaluate("document.activeElement===document.body || !!document.activeElement.closest('dialog[open]')")
            await drawer.get_by_label("Description").fill("Draft preserved")
            await page.keyboard.press("Escape")
            await expect(drawer).not_to_be_visible()
            await expect(trigger).to_be_focused()
            assert await page.evaluate("document.body.style.position") != "fixed"
            if width <= 620:
                assert await page.evaluate("scrollY") == original_scroll
            await trigger.click()
            await expect(drawer.get_by_label("Description")).to_have_value("Draft preserved")
            await drawer.get_by_role("button", name="Date").click()
            await expect(drawer.get_by_role("dialog", name="Choose date")).to_be_visible()
            await page.keyboard.press("Escape")
            await expect(drawer).to_be_visible()
            if width in (390, 1440):
                await drawer.get_by_label("Description").fill("")
                await page.screenshot(path=OUTPUT / f"entry-drawer-{width}.png", animations="disabled")
            await page.keyboard.press("Escape")
            await expect(drawer).not_to_be_visible()
            await trigger.click()
            await page.keyboard.press("Escape")
            await expect(drawer).not_to_be_visible()
            if width == 390:
                await page.get_by_role("button", name="More", exact=True).click()
                await expect(page.get_by_role("dialog", name="More destinations", exact=True)).to_be_visible()
                await page.go_back()
                await expect(page.get_by_role("heading", name="Overview", exact=True)).to_be_visible()
            if width == 1440:
                await report_race(page)
            assert not errors, errors
            print(f"{width}×{height}: routes, inline budget, locked editor, keyboard and focus passed", flush=True)
            await page.close()


asyncio.run(main())
