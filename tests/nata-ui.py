"""Run against a fresh tests/wealth-ui-server.py instance, never production."""
from pathlib import Path
from playwright.sync_api import sync_playwright,expect
import sys, re
from uuid import uuid4
root='http://127.0.0.1:'+sys.argv[1]
out=Path('artifacts/nata')
out.mkdir(exist_ok=True,parents=True)
errors=[]
expect.set_options(timeout=25000)
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 def start(w):
  global p,width
  width=w
  p=b.new_page(viewport={'width':w,'height':844},has_touch=w<=412,is_mobile=w<=412,reduced_motion='no-preference' if w==390 else 'reduce')
  p.set_default_timeout(30000)
  p.on('pageerror',lambda e:errors.append(str(e)))
 def visit(route):
  p.goto(root+'/#'+route.replace(' ','%20'))
  expect(p.get_by_role('heading',name=route,exact=True,level=1)).to_be_visible()
 def btn(name):return p.get_by_role('button',name=name,exact=True).first
 def state(k):return p.locator('[data-nata="'+k+'"]:visible').first
 def shot(tag,node,pose=None):
  expect(node).to_be_visible()
  node.evaluate('el=>window.scrollTo(0,Math.max(0,scrollY+el.getBoundingClientRect().top-innerHeight*.30))')
  p.wait_for_timeout(250)
  if pose:
   img=node.locator('img[src$="/'+pose+'.webp"]').first
   expect(img).to_be_visible()
   img.evaluate('e=>e.decode()')
   assert img.evaluate('e=>e.naturalWidth>0 && e.alt==="" && !!e.closest("[aria-hidden=true]")')
   if width!=390:assert img.evaluate('e=>getComputedStyle(e).animationName==="none"')
  assert p.evaluate('document.documentElement.scrollWidth<=innerWidth'),(width,tag)
  assert not errors,errors
  p.screenshot(path=out/(str(width)+'-'+tag+'.png'),animations='disabled')
  print(width,tag,flush=True)
 def post(path,**kw):
  r=p.request.post(root+'/api/'+path,data=kw)
  assert r.ok and 'error' not in r.json(),r.text()
 def wait_route(held):
  for _ in range(200):
   if held:return held[0]
   p.wait_for_timeout(50)
  raise AssertionError('Expected API request')
 start(390)
 assert p.request.get(root+'/api/health').json()['demo']
 seed=p.request.get(root+'/api/overview').json()
 assert not seed['accounts'] and len(seed['categories'])==1 and seed['today']=='2026-12-30'
 p.close()
 for w in (390,360,412,1440):
  start(w)
  held=[]
  path='**/api/overview?*'
  p.route(path,lambda route:held.append(route))
  p.goto(root,wait_until='domcontentloaded')
  first=wait_route(held)
  shot('loading',state('loading'),'ledger')
  assert state('loading').locator('.art').evaluate('e=>getComputedStyle(e).animationIterationCount!=="infinite"')
  first.fulfill(status=503,json={'error':'Report temporarily unavailable'})
  shot('failure',p.get_by_role('alert'),'worry')
  p.unroute(path);btn('Retry').click()
  expect(p.get_by_role('heading',level=1,name='Overview')).to_be_visible()
  shot('Overview',p.locator('.overview-pace'),'empty')
  for name,kind,pose in [('Accounts','empty','empty'),('Transactions','empty','empty'),('Dashboard','empty','empty'),('Wealth','empty','empty'),('Savings Goals','empty','empty'),('Savings Circle','empty','empty'),('Annual Budget','schedule','calendar'),('Events','schedule','calendar'),('Monthly Budget','schedule','calendar'),('Forecast','schedule','calendar'),('Receivables','.receivables-hero','empty'),('Split receipt','.receipt-intro','split'),('Guide','.plan-summary','ledger'),('Settings','filtered','empty')]:
   visit(name)
   if name=='Settings':p.get_by_label('Find category').fill('unmatched')
   shot(name.replace(' ',''),p.locator(kind).first if kind.startswith('.') else state(kind),pose)
   if name=='Settings':
    btn('Clear search').click()
    expect(p.get_by_label('Find category')).to_have_value('')
  if w<=412:
   btn('More').click()
   shot('More',p.locator('.more-sheet[open]'))
   p.keyboard.press('Escape')
  p.close()
 start(390)
 day=seed['today']
 post('accounts',id='bank',kind='bank',name='Synthetic bank')
 post('openings',account='bank',date='2026-12-01',amount='12000000')
 post('accounts',id='assets',kind='investment',name='Synthetic stock')
 post('openings',account='assets',date='2026-12-01',amount='2000000')
 post('budgets',category='bills',mode='daily',amount='100000',effective='2026-12-01')
 post('transactions',ref=str(uuid4()),kind='expense',amount='150000',category='bills',date=day,note='Synthetic purchase',**{'from':'bank'})
 post('wealth',ref=str(uuid4()),action='goal',goal='goal',name='Rainy day',target='1000000',due='2027-03-01')
 post('wealth',ref=str(uuid4()),action='allocation',goal='goal',account='bank',date=day,quantity='1000000',direction='reserve')
 p.close()
 for w in (390,360,412,1440):
  start(w)
  visit('Accounts')
  p.locator('.account-main').filter(has_text='Synthetic bank').click()
  p.get_by_label('Balance Check Synthetic bank').click()
  shot('hint',state('hint'),'ledger')
  expect(p.get_by_text('First observation')).to_be_visible()
  visit('Monthly Budget')
  shot('alert',state('alert'),'worry')
  btn('Review spending').click()
  expect(btn('Synthetic purchase')).to_be_visible()
  search=p.get_by_role('searchbox',name='Search')
  search.fill('impossible-match')
  shot('filtered',state('filtered'),'empty')
  btn('Reset filters').click()
  expect(search).to_have_value('')
  expect(btn('Synthetic purchase')).to_be_visible()
  visit('Wealth')
  p.locator('summary').filter(has_text='Synthetic stock').first.click()
  shot('missing-mark',state('alert'),'worry')
  visit('Savings Goals')
  p.locator('summary').filter(has_text='Rainy day').first.click()
  shot('milestone',state('milestone'),'celebrate')
  if w!=390:p.close();continue
  visit('Transactions')
  path='**/api/transactions?*'
  held=[];p.route(path,lambda r:held.append(r))
  expect(btn('Synthetic purchase')).to_be_visible()
  search.fill('Synthetic purchase')
  shot('waiting-list',state('loading'),'ledger')
  wait_route(held).fulfill(status=503,json={'error':'Journal service unavailable'})
  shot('failed-list',state('error'),'worry')
  p.unroute(path);btn('Retry transactions').click()
  expect(btn('Synthetic purchase')).to_be_visible()
  path='**/api/insights/wealth-change?*'
  p.route(path,lambda r:r.fulfill(status=503,json={'error':'Report unavailable'}))
  visit('Dashboard');shot('failed-bridge',state('error'),'worry')
  p.unroute(path);btn('Retry bridge').click();expect(p.locator('.bridge .totals')).to_be_visible()
  visit('Split receipt')
  reading=[]
  p.route('**/api/receipt-text',lambda r:reading.append(r))
  import base64
  tiny=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')
  p.locator('input[type=file]').set_input_files({'name':'scan.png','mimeType':'image/png','buffer':tiny})
  shot('scan',state('loading'),'ledger')
  wait_route(reading).fulfill(status=503,json={'error':'Scan unavailable. Enter the receipt manually.'})
  shot('scan-error',state('error'),'worry')
  for label,value in [('Merchant','Synthetic receipt'),('Subtotal (IDR)','150000'),('Total printed (IDR)','150000'),('Person 1','Test participant')]:
   p.get_by_label(label,exact=True).fill(value)
  for label,id in [('Paid from','bank'),('Expense category','bills')]:
   p.get_by_role('combobox',name=re.compile('^'+label)).click()
   p.locator('.choice-popover:popover-open [data-value="'+id+'"]').click()
  held=[];refresh=[]
  p.route('**/api/split-receipts',lambda r:held.append(r) if r.request.method=='POST' else r.continue_())
  p.route('**/api/overview?*',lambda r:refresh.append(r))
  btn('Record split receipt').click()
  shot('split-progress',state('split'),'split')
  wait_route(held).continue_()
  shot('success',p.locator('.save-toast'),'celebrate')
  request=wait_route(refresh)
  expect(p.locator('.receivables-hero .safe')).to_have_text('Updating…')
  expect(p.locator('.receivables-list')).to_have_count(0)
  expect(p.locator('.loading-nata')).to_have_count(0)
  request.continue_()
  expect(p.locator('.receipt-list')).to_contain_text('Synthetic receipt')
  expect(p.locator('.receivables-hero .safe')).to_have_text('Rp 75.000')
  shot('split-saved',p.locator('.receivables-hero'),'split')
  p.close()
 assert not errors,errors
 print('Nata browser checks passed',flush=True)
