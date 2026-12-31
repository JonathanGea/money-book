"""Read-only journal interaction and responsive layout tests, on synthetic preview."""
import os
from pathlib import Path
from playwright.sync_api import sync_playwright,expect

url=os.getenv('MONEYBOOK_TEST_URL','http://127.0.0.1:3000')
evidence=Path(os.getenv('MONEYBOOK_ARTIFACTS','artifacts/activity-test'))
evidence.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path='/usr/bin/chromium')
 errors=[]
 for width in (320,390,360,412,768,1024,1440):
  height=760 if width<620 else 900
  mobile=width<620
  page=browser.new_page(viewport={'width':width,'height':height},has_touch=width<=1024,is_mobile=mobile,reduced_motion='no-preference' if width==390 else 'reduce')
  page.on("pageerror",lambda e:errors.append(str(e)))
  page.set_default_timeout(4500)
  def button(name):return page.get_by_role('button',name=name,exact=True)
  def check():
   assert page.evaluate('document.documentElement.scrollWidth<=innerWidth'),width
   assert page.locator('.ledger-row').evaluate_all('rows=>rows.every(r=>r.scrollWidth<=r.clientWidth&&r.offsetHeight>=44)')
  def snap(label):
   check()
   if width in (320,390,1440,360,412,768):page.screenshot(path=evidence/f'Activity-{label}-{width}.png',animations='disabled')
  def choose(label,value):
   page.locator('.criteria .choice-field').filter(has=page.get_by_text(label,exact=True)).get_by_role('combobox').click()
   page.locator(f'.choice-popover:popover-open [data-value="{value}"]').click()
  assert page.goto(url).ok
  button('Activity' if mobile else 'Transactions').click()
  expect(button('Wallet top-up')).to_be_visible()
  expect(button('Wallet top-up')).to_contain_text('Rp 200.000')
  expect(button('Train tickets')).to_contain_text('−Rp 410.000')
  expect(page.locator('.ledger-day').first).to_have_text('Mon, 28 Dec 2026')
  count=page.locator('.ledger-row').count()
  snap('list')
  if mobile:
   visible=page.locator('.ledger-row').evaluate_all("rows=>rows.filter(x=>x.getBoundingClientRect().bottom<=document.querySelector('.mobile-dock').getBoundingClientRect().top).length")
   print(width,visible,'full rows',flush=True)
   assert visible>=6
  button('Filters').click()
  expect(button('Filters')).to_have_attribute('aria-expanded','true')
  snap('filters')
  if width==390:
   for label,day in [('From','28'),('Until','25')]:
    button(label).click();page.locator('.period-popover:popover-open').get_by_role('button',name='2026-12-'+day,exact=True).click()
   expect(page.get_by_role('alert')).to_be_visible()
   expect(button('Apply filters')).to_be_disabled()
   button('Until').click();page.locator('.period-popover:popover-open').get_by_role('button',name='2026-12-28',exact=True).click()
   choose('Account','bank')
   choose('Category','coffee')
   button('Apply filters').click()
   expect(page.locator('.ledger-row')).to_have_count(1)
   expect(button('Coffee stop')).to_be_visible()
   snap('filtered')
   page.locator('.refine').click()
   button('Reset all').click()
   expect(page.locator('.ledger-row')).to_have_count(count)
   button('Filters').click()
  choose('Category','coffee')
  button('Apply filters').click()
  expect(page.locator('.ledger-row').first).to_contain_text('Coffee stop')
  expect(page.locator('.ledger-row').filter(has_not_text='Coffee stop')).to_have_count(0)
  page.locator('.applied button').first.click()
  expect(page.locator('.ledger-row')).to_have_count(count)
  search=page.get_by_role('searchbox',name='Search')
  search.fill('Train');expect(page.locator('.ledger-row')).to_have_count(1)
  search.fill('nonexistent-item-xyz');expect(page.get_by_text('No transactions found')).to_be_visible()
  button('Clear search').click()
  expect(page.locator('.ledger-row')).to_have_count(count)
  if mobile:button('Train tickets').tap()
  else:button('Train tickets').press('Enter')
  detail=page.get_by_role('region',name='Transaction details')
  expect(detail).to_be_visible()
  expect(detail).to_contain_text('Budget expense')
  snap('detail')
  detail.get_by_role('button',name='Close').click()
  expect(button('Train tickets')).to_be_focused()
  button('Filters').click()
  page.keyboard.press('Escape')
  expect(button('Filters')).to_have_attribute('aria-expanded','false')
  expect(button('Filters')).to_be_focused()
  if width in (320,390,1024):
   sample=page.request.get(url+'/api/transactions').json()[1]
   sample.update(note='Long merchant '+'a'*60,amount='1000000000000.25',spending='1000000000000.25')
   page.route('**/api/transactions?*',lambda r:r.fulfill(json=[sample]))
   search.fill('Long');search.press('Enter')
   expect(page.locator('.ledger-value').first).to_have_text('−Rp 1.000.000.000.000,25')
   page.locator('.ledger-row').first.click()
   check()
  assert not errors,errors
  page.close()
  print('OK',width,flush=True)
