import os
from playwright.sync_api import sync_playwright,expect
with sync_playwright() as p:
 b=p.chromium.launch(executable_path='/usr/bin/chromium')
 for w,motion in [(390,'no-preference'),(1440,'no-preference'),(390,'reduce')]:
  page=b.new_page(viewport={'width':w,'height':850},reduced_motion=motion)
  page.goto(os.getenv('MONEYBOOK_TEST_URL','http://127.0.0.1:3000'))
  entry=page.get_by_role('button',name='Quick add' if w<620 else 'Quick entry')
  entry.click()
  dlg=page.get_by_role('dialog',name='Transaction')
  expect(dlg).to_be_visible()
  if motion!='reduce':
   assert dlg.evaluate("(el)=>parseFloat(getComputedStyle(el).transitionDuration)>0")
  else:
   assert dlg.evaluate("(el)=>getComputedStyle(el).transitionDuration.split(',').every(x=>parseFloat(x)===0)")
  page.keyboard.press('Escape')
  expect(dlg).not_to_be_visible()
  expect(entry).to_be_focused()
  if w<620:
   page.get_by_role('button',name='More',exact=True).click()
   menu=page.get_by_role('dialog',name='More destinations')
   expect(menu).to_be_visible()
   menu.get_by_role('button',name='Receivables').click()
   expect(menu).not_to_be_visible()
  else:
   page.get_by_role('button',name='Receivables',exact=True).click()
  expect(page.get_by_role('heading',name='Receivables')).to_be_visible()
  claim=page.locator('.claim').first
  claim.locator('summary').click()
  expect(claim.get_by_role('button',name='Collect payment')).to_be_visible()
  claim.locator('summary').click()
  expect(claim.get_by_role('button',name='Collect payment')).not_to_be_visible()
  print(w,motion,'motion and focus passed')
  page.close()
