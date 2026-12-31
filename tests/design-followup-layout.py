"""Read-only checks against the served preview."""
import os
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

URL=os.getenv("MONEYBOOK_TEST_URL","http://127.0.0.1:3000")
ART=Path(os.getenv("MONEYBOOK_ARTIFACTS","artifacts/pocket-jade-review"))
ART.mkdir(parents=True,exist_ok=True)

with sync_playwright() as playwright:
    browser=playwright.chromium.launch(executable_path="/usr/bin/chromium")
    for width in (360,390,412,1440):
        height=900 if width==1440 else 760
        page=browser.new_page(viewport={"width":width,"height":height},has_touch=width<500,reduced_motion="reduce")
        errors=[]
        page.on("pageerror",lambda e:errors.append(str(e)))
        for route in ("Accounts","Wealth","Events","Monthly Budget","Dashboard"):
            response=page.goto(URL+"/#"+route.replace(" ","%20"))
            assert response is None or response.ok
            expect(page.get_by_role("heading",name=route,exact=True)).to_be_visible()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"),(width,route)
            if width<500 and route in ("Accounts","Wealth","Events","Monthly Budget"):
                expect(page.locator(".bottom-nav button").filter(has_text="More")).to_have_attribute("aria-current","location")
            if route=="Accounts":
                expect(page.get_by_text("Family Savings Circle",exact=True)).to_be_visible()
            if route=="Monthly Budget":
                summary=page.get_by_role("region",name="Monthly budget totals")
                expect(summary).to_be_visible()
                assert summary.bounding_box()["y"]<height/2
                assert summary.evaluate("el=>[...el.querySelectorAll('dd')].every(n=>n.scrollWidth<=n.clientWidth)")
                page.screenshot(path=ART/f"monthly-budget-preview-{width}.png",animations="disabled")
        trigger=page.get_by_role("button",name="Quick entry" if width==1440 else "Quick add",exact=True)
        trigger.click()
        editor=page.get_by_role("dialog",name="Transaction",exact=True)
        expect(editor).to_be_visible()
        assert editor.evaluate("el=>getComputedStyle(el.querySelector('.choice-field')).rowGap")=="7px"
        page.keyboard.press("Escape")
        expect(editor).not_to_be_visible()
        expect(trigger).to_be_focused()
        assert not errors,errors
        print(f"{width}×{height}: live Accounts, Wealth, Events, Monthly Budget, Dashboard and Quick Entry passed")
        page.close()
