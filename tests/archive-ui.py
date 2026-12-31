"""Only against a disposable fixture. Persist and restore a category flag, verify filter focus."""
from playwright.sync_api import sync_playwright,expect
import sys
base='http://127.0.0.1:'+sys.argv[1]
expect.set_options(timeout=20000)
with sync_playwright() as pw:
 p=pw.chromium.launch(executable_path='/usr/bin/chromium').new_page(viewport=dict(width=390,height=844),has_touch=True,is_mobile=True)
 assert p.request.get(base+'/api/health').json()['demo']
 p.goto(base+'/#Settings')
 def original():
  return next(c for c in p.request.get(base+'/api/overview').json()['categories'] if c['id']=='bills')
 assert not original()['archived']
 for save,flag in [(False,False),(True,True),(False,True),(True,False)]:
  p.get_by_label('Find category').fill('Bills')
  p.locator('.directory .edit-action').first.click()
  chk=p.get_by_label('Archive category')
  chk.press('Space')
  assert chk.is_checked()!=original()['archived']
  if save and flag:
   p.get_by_role('button',name='Effective date').click()
   p.get_by_role('button',name='2026-12-29',exact=True).click()
  if save:
   with p.expect_response('**/api/categories') as response:
    p.get_by_role('button',name='Save',exact=True).click()
   assert response.value.ok,response.value.text()
  else:p.keyboard.press('Escape')
  expect(p.locator('dialog[open]')).to_have_count(0)
  expect(p.get_by_label('Find category')).to_have_value('Bills')
  assert original()['archived']==flag
  print('Save' if save else 'Cancel','persisted archived =',flag,flush=True)
  p.reload()
  expect(p.get_by_label('Find category')).to_be_visible()
 p.get_by_label('Find category').fill('Bills')
 p.locator('.directory .edit-action').first.click()
 p.get_by_label('Archive category').press('Space')
 p.get_by_role('button',name='Save',exact=True).click()
 expect(p.get_by_role('alert')).to_contain_text('Versi kategori sudah ada')
 assert not original()['archived']
 p.screenshot(path='artifacts/refine/same-day.png')
 p.keyboard.press('Escape')
 print('Same-day conflict visible, no persisted change')
 p.goto(base+'/#Transactions')
 q=p.get_by_role('searchbox',name='Search',exact=True)
 q.focus()
 print(q.evaluate('e=>[e,e.parentElement].map(x=>{let c=getComputedStyle(x);return [c.borderRadius,c.outline,c.boxShadow]})'))
 p.screenshot(path='artifacts/refine/activity-search.png')
