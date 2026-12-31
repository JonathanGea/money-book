from playwright.sync_api import sync_playwright, expect
import sys,json
base='http://127.0.0.1:'+sys.argv[1]
stage=sys.argv[2]
out='artifacts/refine/'
with sync_playwright() as pw:
 expect.set_options(timeout=20000)
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 for w in ([390] if stage=='before' else [390,360,412,1440]):
  p=b.new_page(viewport=dict(width=w,height=844),is_mobile=w<500,has_touch=w<500,reduced_motion='reduce' if w in (360,412) else 'no-preference')
  p.set_default_timeout(25000)
  def visit(name):
   p.goto(base+'/#'+name)
   expect(p.get_by_role('heading',level=1,name=name)).to_be_visible()
  def shot(tag):
   p.wait_for_timeout(300)
   assert p.evaluate('document.documentElement.scrollWidth<=innerWidth')
   p.screenshot(path=out+stage+str(w)+'-'+tag+'.png')
  visit('Overview')
  p.locator('.cash-summary').scroll_into_view_if_needed()
  shot('risk')
  if stage=='after':
   btt=p.get_by_role('button',name='View breakdown',exact=True)
   btt.focus()
   y=p.evaluate('scrollY')
   btt.press('Space')
   fold=p.locator('#cash-breakdown')
   timing=fold.evaluate('e=>[getComputedStyle(e).transitionDuration,e.getAnimations().map(a=>a.effect.getTiming().duration)]')
   print('fold',w,timing)
   assert (timing[0]=='0s')==(w in (360,412))
   shot('expanded')
   assert p.evaluate('scrollY')==y
   p.get_by_role('button',name='Hide breakdown').press('Enter')
   expect(fold).to_have_attribute('inert','')
  visit('Accounts')
  p.locator('.account-row').first.wait_for()
  shot('accounts')
  if stage=='after':
   p.locator('.account-main').first.click()
   p.locator('.recon summary').first.click()
   expect(p.locator('.recon p').first).to_be_visible()
   shot('check')
   p.keyboard.press('Escape')
   expect(p.locator('.account-main').first).to_be_focused()
   p.locator('.account-main').filter(has_text='Family Savings Circle').click()
   expect(p.locator('.account-sheet .recon')).to_have_count(0)
   p.keyboard.press('Escape')
  visit('Settings')
  q=p.get_by_label('Find category')
  q.scroll_into_view_if_needed()
  shot('search')
  rect=q.bounding_box()
  q.focus()
  assert rect==q.bounding_box()
  shot('focus')
  print(w,q.evaluate('e=>[e,e.parentElement].map(x=>{let c=getComputedStyle(x);return [c.outline,c.borderRadius,c.border,c.backgroundColor]})'))
  pencil=p.locator('.category-search ~ .activity .edit-action').first
  pencil.evaluate('e=>e.scrollIntoView({block:"center"})')
  y=p.evaluate('scrollY')
  pencil.click()
  if stage=='after':
   dlg=p.locator('dialog[open]')
   print('sheet',w,dlg.evaluate('e=>[getComputedStyle(e).transitionDuration,document.body.style.position]'))
   assert p.evaluate('document.body.style.position')=='fixed'
  chk=p.get_by_label('Archive category')
  chk.scroll_into_view_if_needed()
  shot('editor')
  chk.focus()
  chk.press('Space')
  expect(chk).to_be_checked()
  shot('checkbox')
  print(chk.evaluate('e=>[getComputedStyle(e).accentColor,e.getBoundingClientRect().width,e.parentElement.offsetHeight]'))

  if stage=='before':continue
  p.get_by_role('button',name='Cancel',exact=True).click()
  expect(pencil).to_be_focused()
  assert p.evaluate('scrollY')==y and p.evaluate('document.body.style.position')!='fixed'
  pencil.click()
  expect(chk).not_to_be_checked()
  p.keyboard.press('Escape')
  if w==390:
   for title in ['Blueberry','Lagoon','Ink Mint','Jade']:
    radio=p.get_by_role('radio',name=title,exact=True)
    radio.focus()
    radio.press('Space')
    expect(radio).to_be_checked()
    shot(title+'-radio')
    pencil.click()
    chk.focus()
    chk.press('Space')
    assert chk.evaluate('e=>getComputedStyle(e).backgroundColor===getComputedStyle(document.querySelector("dialog[open] .submit")).backgroundColor')
    shot(title+'-checked')
    chk.evaluate('e=>e.indeterminate=true')
    shot(title+'-mixed')
    chk.evaluate('e=>e.disabled=true')
    shot(title+'-disabled')
    p.keyboard.press('Escape')
  p.close()
