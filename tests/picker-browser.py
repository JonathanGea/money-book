import os
from playwright.sync_api import expect,sync_playwright
url=os.environ.get('MONEYBOOK_TEST_URL','http://127.0.0.1:3000')
with sync_playwright() as p:
 b=p.chromium.launch(executable_path='/usr/bin/chromium')
 for w in (360,390,768,1024,1440):
  page=b.new_page(viewport={'width':w,'height':900},has_touch=w<621,reduced_motion='reduce')
  errors=[]
  page.on('pageerror',lambda e:errors.append(str(e)))
  assert page.goto(url).status==200
  expect(page.get_by_role('heading',name='Safe to spend')).to_be_visible()
  assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
  period=page.get_by_role('button',name='Period',exact=True)
  expect(period).to_have_attribute('data-value','2026-12')
  period.click()
  dialog=page.get_by_role('dialog',name='Choose period')
  expect(dialog.get_by_role('button',name='Dec',exact=True)).to_have_attribute('aria-pressed','true')
  if w==1024:
   page.screenshot(path='artifacts/pocket-jade-tablet-picker.png')
  dialog.get_by_role('button',name='Nov',exact=True).focus()
  page.keyboard.press('Enter')
  expect(period).to_have_attribute('data-value','2026-11')
  period.click()
  dialog.get_by_role('button',name='Choose year').click()
  dialog.get_by_role('button',name='2027',exact=True).click()
  dialog.get_by_role('button',name='Jan',exact=True).click()
  expect(period).to_have_attribute('data-value','2027-01')
  period.click()
  page.keyboard.press('Escape')
  expect(period).to_be_focused()
  period.click()
  dialog.get_by_role('button',name='This month').click()
  expect(period).to_have_attribute('data-value','2026-12')
  if w<621:
   page.get_by_role('button',name='Activity',exact=True).click()
  else:
   collapse=page.get_by_role('button',name='Collapse sidebar')
   collapse.click()
   expect(page.locator('.shell')).to_have_class('shell rail-compact')
   page.set_viewport_size({'width':390,'height':900})
   expect(page.get_by_role('navigation',name='Mobile navigation')).to_be_visible()
   page.set_viewport_size({'width':w,'height':900})
   page.reload()
   expect(page.get_by_role('button',name='Expand sidebar')).to_be_visible()
   page.get_by_role('button',name='Expand sidebar').click()
   page.get_by_role('button',name='Transactions',exact=True).click()
  page.get_by_role('button',name='Filters',exact=True).click()
  date=page.get_by_role('button',name='From',exact=True)
  date.click()
  page.get_by_role('button',name='2026-12-15',exact=True).click()
  expect(date).to_have_attribute('data-value','2026-12-15')
  assert not errors,errors
  print(w,'month, year, day and layout passed')
  page.close()
