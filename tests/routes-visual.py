"""Capture synthetic preview routes without writing to the API."""
from playwright.sync_api import sync_playwright,expect
from pathlib import Path
import os,sys
from urllib.parse import quote
routes=['Overview','Dashboard','Transactions','Accounts','Receivables','Split receipt','Monthly Budget','Annual Budget','Events','Wealth','Forecast','Settings','Guide','More','Entry']
out=Path(os.getenv('SHOTS','artifacts/pages'))
out.mkdir(exist_ok=True,parents=True)
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path="/usr/bin/chromium")
 errors=[]
 for w in map(int,sys.argv[1:]):
  page=browser.new_page(viewport={'width':w,'height':760 if w<620 else 900},reduced_motion="reduce",is_mobile=w<621,has_touch=w<=1024)
  page.set_default_timeout(6000)
  page.on('pageerror',lambda e:errors.append(str(e)))
  page.goto('http://127.0.0.1:3000/')
  page.locator('.clean-recent .activity').first.wait_for()
  for i,r in enumerate(routes):
   if r=='Entry':
    page.get_by_role('button',name='Quick add' if w<=620 else 'Quick entry',exact=True).click()
    page.locator('.entry-dialog[open]').wait_for()
   elif r=='More' and w<621:
    page.get_by_role('button',name='More',exact=True).click()
    page.locator('.more-sheet[open]').wait_for()
    page.screenshot(path=out/f'{w}-{i:02}.png',animations='disabled')
    page.keyboard.press('Escape')
    page.wait_for_timeout(120)
    continue
   else:
    page.evaluate('hash=>location.hash=hash',quote(r))
    page.get_by_role('heading',name=r,exact=True,level=1).wait_for()
   page.wait_for_timeout(110)
   if r=='Transactions':page.locator('.ledger-row').first.wait_for()
   page.evaluate('document.fonts.ready')
   page.screenshot(path=out/f'{w}-{i:02}.png',animations='disabled')
   if page.evaluate("document.documentElement.scrollWidth>innerWidth"): errors.append((w,r,'overflow'))
  page.close()
  print(w,errors,flush=True)
 assert not errors,errors
