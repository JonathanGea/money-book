from playwright.sync_api import sync_playwright,expect
from pathlib import Path
import json,os,sys
out=Path('artifacts/guide')
out.mkdir(exist_ok=True,parents=True)
origin=os.environ.get('MONEYBOOK_TEST_URL','http://127.0.0.1:3000').rstrip('/')+'/'
index=json.load(open('MONEYBOOK-METRICS.json'))
routes={r['name'] for r in index['routes']}
assert len(routes)==16 and len(index['metrics'])==41
cases=json.load(open('MONEYBOOK-GUIDE-VERIFICATION.json'))['cases']
assert [x['scenario']['gap'] for x in cases]==['1500000','0','0','1500000']
expect.set_options(timeout=16000)
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 print('Chromium',b.version)
 for w in map(int,sys.argv[1:] or [390,360,412,1440]):
  mobile=w<500
  reduce=w in [360,412]
  p=b.new_page(viewport={'width':w,'height':844 if mobile else 900},is_mobile=mobile,has_touch=mobile,reduced_motion='reduce' if reduce else 'no-preference')
  errors=[]
  p.on('pageerror',lambda e:errors.append(str(e)))
  assert p.request.get(origin+'api/health').json()['demo']
  p.goto(origin+'#Settings')
  def click(x):x.tap() if mobile else x.click()
  def shot(name):p.screenshot(path=out/f'{w}-{name}.png')
  def heading(name):expect(p.locator('h1')).to_have_text(name)
  heading('Settings')
  click(p.get_by_role('button',name='Open guide' if mobile else 'Guide',exact=True).first)
  heading('Guide')
  search=p.get_by_label('Search Guide')
  sel=p.get_by_label('Filter by page')
  topics=p.locator('.topics>details')
  expect(topics).to_have_count(23)
  assert set(topics.evaluate_all('xs=>xs.map(x=>x.dataset.pageName)'))==routes
  p.wait_for_timeout(350)
  shot('index')
  search.fill('xxxnonexistent')
  expect(p.get_by_text('No matching topics')).to_be_visible()
  click(p.get_by_text('Clear search'))
  expect(search).to_be_focused()
  search.fill('arisan')
  expect(p.locator('[data-page-name="Savings Circle"]')).to_be_visible()
  search.fill('thr')
  sel.select_option('Forecast')
  expect(topics).to_have_count(1)
  click(topics.locator('summary').first)
  rules=topics.locator('.rules summary')
  rules.press('Enter')
  expect(topics.locator('.rules p')).to_be_visible()
  for token in ['tanggal 27','tanggal 26','2 Februari','Rp1,5 juta','Rp3,5 juta']:expect(topics).to_contain_text(token)
  p.wait_for_timeout(250)
  shot('thr')
  rules.press('Space')
  expect(topics.locator('.rules p')).to_be_hidden()
  click(p.get_by_text('Reset filters'))
  expect(search).to_be_focused()
  flows=0
  for i in range(23):
   t=topics.nth(i)
   s=t.locator('summary').first
   if t.get_attribute('open') is None:s.press('Enter')
   ex=t.locator('.explanation')
   expect(ex).to_be_visible()
   assert (ex.evaluate('e=>getComputedStyle(e).animationName')=='none')==reduce
   t.locator('.rules summary').press('Space')
   expect(t.locator('.rules p')).to_be_visible()
   expect(ex.locator('h3')).to_have_text('Example')
   assert not ex.locator('ol').evaluate_all('els=>els.some(e=>e.scrollWidth>e.clientWidth+1)')
   assert p.evaluate('document.documentElement.scrollWidth<=innerWidth')
   for ol in ex.locator('ol').all():
    flows+=1
    assert ol.evaluate('e=>getComputedStyle(e).flexDirection')==('column' if mobile else 'row')
    assert ol.locator('li b').count()>=2
   if i==0:
    s.evaluate('e=>window.scrollTo(0,scrollY+e.getBoundingClientRect().top-72)')
    p.wait_for_timeout(350)
    shot('cash')
   s.press('Space')
   expect(ex).to_be_hidden()
  body=p.locator('.topics').text_content()
  assert all(x in body for x in ['409','WIB','FDLY']) and 'mermaid' not in body.lower()
  print(w,'23 topics',flows,'flows, reduced motion',reduce)
  for name in sorted(routes-{'Guide'}) if w==390 else ['Monthly Budget']:
   sel.select_option(name)
   click(topics.first.locator('summary').first)
   click(topics.first.get_by_role('button',name='Open '+name,exact=True))
   heading(name)
   print(w,'opened',name)
   p.go_back()
   heading('Guide')
  assert not errors,errors
  p.close()
  print(w,'PASS')
 b.close()
