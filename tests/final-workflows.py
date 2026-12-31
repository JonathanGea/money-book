"""Write-oriented QA. Use a disposable, in-memory synthetic test server."""
import os
import re
from pathlib import Path
from decimal import Decimal
from PIL import Image, ImageDraw, ImageFont
from playwright.sync_api import expect, sync_playwright

URL = os.getenv("MONEYBOOK_TEST_URL", "http://127.0.0.1:3011")
ART = Path(os.getenv("MONEYBOOK_ARTIFACTS", "/tmp/moneybook-next-workflows"))
ART.mkdir(parents=True, exist_ok=True)

def choose(scope, label, value):
    scope.get_by_role("combobox", name=re.compile("^" + re.escape(label) + " ")).click()
    scope.locator(".choice-popover:popover-open").locator(f'[data-value="{value}"]').click()

def response(page, endpoint, trigger):
    with page.expect_response(lambda r: r.url.endswith("/api/"+endpoint) and r.request.method == "POST") as saved:
        trigger()
    assert saved.value.ok, saved.value.text()
    assert not saved.value.json().get("error")

def image():
    receipt=Image.new("RGB",(920,390),"white")
    drawer=ImageDraw.Draw(receipt)
    font=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",36)
    for i,line in enumerate(("WARUNG KOPI","2026-12-27","3 x Coffee and lunch","Subtotal 135.000","Tax 12.000","Service 5.000","Discount 2.000","TOTAL Rp 150.000")):
        drawer.text((45,10+i*45),line,font=font,fill="black")
    path=ART/"synthetic-receipt.png"
    receipt.save(path)
    return path

def idr(value):
    return Decimal(str(value))

with sync_playwright() as p:
    browser=p.chromium.launch(executable_path="/usr/bin/chromium")
    context=browser.new_context(viewport={"width":390,"height":760},has_touch=True,reduced_motion="reduce")
    page=context.new_page()
    errors=[]
    page.on("pageerror",lambda error:errors.append(str(error)))
    assert page.request.get(URL+"/api/health").json()["demo"] is True
    context.tracing.start(screenshots=True,snapshots=True,sources=False)
    page.goto(URL)
    page.get_by_role("button",name="More",exact=True).tap()
    more=page.get_by_role("dialog",name="More destinations")
    expect(more).to_be_visible()
    assert page.evaluate("document.body.style.position")== "fixed"
    page.screenshot(path=ART/"more-sheet-390.png")
    more.get_by_role("button",name="Receivables",exact=True).tap()
    expect(page.get_by_role("heading",name="Outstanding",exact=True)).to_be_visible()
    data=lambda:page.request.get(URL+"/api/overview").json()
    def snapshot():
        report=data()
        bank=next(row for row in report["accounts"] if row["id"]=="bank")
        claims=sum(idr(row["outstanding"]) for row in report["receivables"])
        return (idr(bank["balance"]),claims,idr(report["summary"]["spending"]),idr(report["summary"]["earnings"]))

    before=snapshot()
    page.get_by_role("button",name="Split receipt",exact=True).tap()
    page.get_by_label("Choose a photo").set_input_files(image())
    expect(page.get_by_text("Scanned text",exact=True)).to_be_visible(timeout=15000)
    page.get_by_role("button",name="Use detected fields").tap()
    expect(page.get_by_label("Merchant")).to_have_value("WARUNG KOPI")
    expect(page.get_by_label("Total printed (IDR)")).to_have_value("150000")
    choose(page,"Expense category","meals")
    for label,value in [
        ("Subtotal (IDR)","135000"),("Tax (IDR)","12000"),("Service (IDR)","5000"),
        ("Receipt discount (IDR)","2000"),("Person 1","Alex")]:
        page.get_by_label(label,exact=True).fill(value)
    page.get_by_role("button",name="Add person",exact=True).tap()
    page.get_by_label("Person 2",exact=True).fill("Dewi")
    expect(page.get_by_role("region",name="Review shares").get_by_text("Rp 50.000",exact=True)).to_have_count(3)
    page.get_by_role("radio",name="By item",exact=True).check()
    page.get_by_role("button",name="Add item",exact=True).tap()
    item=page.get_by_role("group",name="Item 1",exact=True)
    item.get_by_label("Name",exact=True).fill("Coffee and lunch")
    item.get_by_label("Quantity",exact=True).fill("3")
    item.get_by_label("Unit price (IDR)").fill("45000")
    for person in ["Me","Alex","Dewi"]:
        item.get_by_role("checkbox",name=person,exact=True).check()
    expect(page.get_by_role("region",name="Review shares").get_by_text("Rp 50.000",exact=True)).to_have_count(3)
    page.get_by_role("region",name="Review shares").scroll_into_view_if_needed()
    page.screenshot(path=ART/"split-review-390.png")
    response(page,"split-receipts",lambda:page.get_by_role("button",name="Record split receipt").click())
    expect(page.get_by_role("heading",name="By receipt")).to_be_visible()
    after=snapshot()
    assert after==(before[0]-150000,before[1]+100000,before[2]+50000,before[3]),(before,after)
    summary=page.locator(".receipt-list summary").filter(has_text="WARUNG KOPI")
    summary.tap()
    expect(page.locator(".receipt-list").get_by_text("Rp 50.000 remaining",exact=True)).to_have_count(2)
    claim=page.locator(".claim").filter(has_text="Alex")
    claim.locator("summary").tap()
    claim.get_by_role("button",name="Collect payment").tap()
    editor=page.get_by_role("dialog",name="Receivable")
    editor.get_by_label("Amount (IDR)").fill("20000.25")
    response(page,"receivables",lambda:editor.get_by_role("button",name="Save",exact=True).tap())
    expect(claim.get_by_text("Partially paid")).to_be_visible()
    paid=snapshot()
    assert paid==(after[0]+Decimal("20000.25"),after[1]-Decimal("20000.25"),after[2],after[3])
    page.goto(URL+"/#Settings")
    page.get_by_role("button",name="Add category",exact=True).tap()
    editor=page.get_by_role("region",name="Category",exact=True)
    editor.get_by_label("Name",exact=True).fill("Garden tools")
    editor.locator(".icon-picker summary").tap()
    editor.get_by_label("Search icons").fill("Home")
    editor.get_by_role("button",name="Housing icon",exact=True).tap()
    expect(editor.get_by_role("button",name="Housing icon",exact=True)).to_have_attribute("aria-pressed","true")
    page.screenshot(path=ART/"category-icon-picker-390.png")
    response(page,"categories",lambda:editor.get_by_role("button",name="Save",exact=True).tap())
    new_cat=lambda:next(c for c in data()["categories"] if c["name"]=="Garden tools")
    assert new_cat()["icon_key"]=="home"
    page.reload()
    row=page.locator(".activity").filter(has_text="Garden tools")
    row.get_by_role("button",name="Edit").tap()
    editor.locator(".icon-picker summary").tap()
    editor.get_by_role("button",name="Use default",exact=True).tap()
    response(page,"categories",lambda:editor.get_by_role("button",name="Save",exact=True).tap())
    assert new_cat()["icon_key"] is None
    assert not errors,errors
    context.tracing.stop(path=ART/"moneybook-workflow-trace.zip")
    print("Local OCR, reviewed item split, two participations, exact partial collection, icon search/save/reset, More focus and touch passed")
