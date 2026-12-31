"""Run on a disposable empty synthetic Fastify instance. See ASTRA-HANDOFF.md."""
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
from uuid import uuid4
import sys
origin='http://127.0.0.1:'+sys.argv[1]
out=Path('artifacts/wealth')
out.mkdir(parents=True,exist_ok=True)
day='2026-12-30'
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path='/usr/bin/chromium')
 p=browser.new_page(viewport={'width':390,'height':844},has_touch=True,is_mobile=True)
 p.set_default_timeout(20000)
 errors=[]
 p.on('pageerror',lambda e:errors.append(str(e)))
 assert p.request.get(origin+'/api/health').json()['demo']
 def post(route,**data):
  r=p.request.post(origin+'/api/'+route,data=data)
  assert r.ok and 'error' not in r.json(),r.text()
  return r.json()
 def action(command,**data):
  return post('wealth',action=command,ref=str(uuid4()),**data)
 def visit(name):
  p.goto(origin+'/#'+name.replace(' ','%20'))
  expect(p.get_by_role('heading',level=1,name=name,exact=True)).to_be_visible()
  p.wait_for_timeout(300)
 def button(name):
  return p.get_by_role('button',name=name,exact=True).first
 def snapshot(name):
  assert p.evaluate('document.documentElement.scrollWidth<=innerWidth'),name
  p.screenshot(path=out/(name+'.png'),animations='disabled')
 def expand(name):
  row=p.locator('.wealth-core summary').filter(has_text=name).first
  if not row.evaluate('s=>s.parentElement.open'):
   row.click()
 def fill(fields):
  dialog=p.locator('dialog.wealth-sheet')
  expect(dialog).to_be_visible()
  assert p.evaluate("document.body.style.position==='fixed'")
  for label,value in fields.items():
   el=dialog.get_by_label(label,exact=True).first
   if el.evaluate('e=>e.tagName')=='SELECT':el.select_option(label=value)
   elif isinstance(value,bool):el.set_checked(value)
   else:el.fill(value)
 def save(fields,invalid=False):
  fill(fields)
  dialog=p.locator('dialog.wealth-sheet')
  dialog.get_by_role('button',name='Save',exact=True).click()
  if invalid:
   expect(dialog.get_by_role('alert')).to_be_visible()
  else:
   expect(dialog).not_to_be_visible()
   assert p.evaluate("document.body.style.position!=='fixed'")
 def account(id,kind,amount=None):
  post('accounts',id=id,name=id,kind=kind,due_day=10 if kind=='credit' else None)
  if amount:post('openings',account=id,date='2026-12-01',amount=amount)
 assert not p.request.get(origin+'/api/wealth').json()['holdings'],'Use a fresh empty test database'
 account('Operating','bank','35000000')
 account('Rainy day','bank','10000000')
 account('Card','credit','-2000000')
 account('Round','arisan','10000000')
 account('Equity','investment')
 account('Term','investment')
 for name,instrument,cost in [('Equity','share','8000000'),('Term','deposit','15000000')]:
  action('instrument',account=name,instrument=instrument,quantity_mode='fraction',liquidity='locked' if name=='Term' else 'sale',available_on='2027-06-29',settlement_days=2)
  action('buy',account=name,cash='Operating',date='2026-12-01',quantity='1',amount=cost,fees='0',taxes='0')
 post('valuations',account='Equity',date=day,value='8000000',verified=True,exit_cost='50000')
 action('deposit',account='Term',bank='Green Bank',principal='15000000',opened='2026-12-01',maturity='2027-06-29',annual_rate='0.04',interest_tax='0.2',term_year_fraction='0.5',payout='maturity',rollover=False,early='prohibited')
 for goal,asset,q in [('Emergency','Rainy day','10000000'),('Reserve','Term','1')]:
  action('goal',goal=goal,name=goal,target='15000000',emergency=goal=='Emergency')
  action('allocation',goal=goal,account=asset,date=day,quantity=q,direction='reserve')
 post('arisan-slots',id='slot',account='Round',name='Circle A',opening_paid='10000000',opening_received='0',payout_right='10000000')
 action('circle_terms',slot='slot',date=day,incurred_total='10000000')
 visit('Overview')
 p.locator('.cash-summary .reveal').click()
 p.get_by_label('Reserve through').fill('2027-01-15')
 button('Apply').click()
 expect(p.locator('.pocket-hero .safe')).to_have_text('Rp 10.000.000')
 expect(p.locator('.cash-summary')).to_contain_text(['Rp 43.000.000'])
 assert 'Rp 53.000.000' in p.locator('.cash-summary').inner_text()
 snapshot('cash')
 visit('Savings Circle')
 expand('Circle A')
 snapshot('circle')
 button('Record payout').click()
 save({'Cash account':'Operating','Amount (Rp)':'3000000'})
 expect(p.locator('.wealth-core')).to_contain_text('Rp 7.000.000')
 button('Write off claim').click()
 save({'Amount (Rp)':'1000000','Confirm permanent write-off':True})
 expect(p.locator('.wealth-core')).to_contain_text('Rp 6.000.000')
 account('House bank','bank','30000000')
 account('Stock','investment')
 account('Gold','investment')
 visit('Savings Goals')
 button('Add goal').click()
 save({'Goal name':'House','Target (Rp)':'30000000'})
 expand('House')
 button('Edit goal').click()
 save({'Due date':'2027-02-01'})
 visit('Wealth')
 p.reload()
 for asset,value in [('Stock','8000000'),('Gold','9000000')]:
  expand(asset)
  button('Set up holding').click()
  save({'Instrument':'share' if asset=='Stock' else 'gold','Quantity mode':'fraction','Liquidity':'sale','Settlement days':'2'})
  button('Buy').click()
  save({'Date':'2026-12-28','Cash account':'House bank','Fraction of original stake':'1','Total paid (Rp)':'10000000','Included fees (Rp)':'0','Included taxes (Rp)':'0'})
  if asset=='Stock':
   button('Add valuation').click()
   save({'Date':'2026-12-29','Current value (Rp)':'10000000','Verified against statement':True})
  button('Add valuation').click()
  save({'Current value (Rp)':value,'Verified against statement':True,'Exit estimate':'Total exit costs','Exit costs (Rp)':'50000'})
  if asset=='Stock':
   expect(p.locator('.wealth-core')).to_contain_text('-20%')
   chart=p.get_by_role('slider',name='Verified valuations')
   chart.hover()
   chart.tap()
   chart.focus()
   chart.press('End')
   assert '8.000.000' in chart.get_attribute('aria-valuetext')
   chart.press('Home')
   assert '10.000.000' in chart.get_attribute('aria-valuetext')
   button('Holding settings').focus()
   y=p.evaluate('scrollY')
   button('Holding settings').click()
   p.keyboard.press('Escape')
   expect(button('Holding settings')).to_be_focused()
   assert abs(p.evaluate('scrollY')-y)<3
   snapshot('stock')
  p.locator('.wealth-core summary').filter(has_text=asset).first.click()
 visit('Savings Goals')
 expand('House')
 for asset,q in [('Stock','0.6'),('Gold','1'),('House bank','10000000')]:
  button('Change allocation').click()
  save({'Account or holding':asset,'Cash (Rp)' if asset=='House bank' else 'Fraction of original stake':q})
 expect(p.locator('details[open] .inside')).to_contain_text('Rp 4.800.000')
 button('Change allocation').click()
 save({'Account or holding':'Stock','Fraction of original stake':'0.5'},True)
 save({'Fraction of original stake':'0.4'})
 p.reload()
 expand('House')
 content=p.locator('.wealth-core details[open]').inner_text()
 for text in ['Rp 27.000.000','Rp 26.900.000','89.7%','Rp 3.100.000','Rp 10.000.000']:
  assert text in content,content
 snapshot('house')
 visit('Wealth')
 expand('Stock')
 button('Add valuation').click()
 save({'Current value (Rp)':'12000000','Verified against statement':True})
 expect(p.locator('.wealth-core')).to_contain_text('+Rp 2.000.000')
 button('Sell or redeem').click()
 save({'Cash account':'House bank','Fraction of original stake':'0.4','Net sale proceeds (Rp)':'5000000','Included fees (Rp)':'0','Included taxes (Rp)':'0'})
 expect(p.locator('.wealth-core')).to_contain_text('post trade')
 button('Add valuation').click()
 save({'Current value (Rp)':'7200000','Verified against statement':True})
 expect(p.locator('.wealth-core')).to_contain_text('+Rp 1.200.000')
 p.locator('.wealth-core summary').filter(has_text='pending').click()
 button('Confirm settlement').click()
 save({})
 expect(p.locator('.wealth-core')).to_contain_text('settled')
 p.reload()
 expand('Term')
 button('Deposit terms').click()
 save({'Early redemption':'allowed','Early penalty rate':'0.005','Accrued interest':'Forfeited'})
 expect(p.locator('.wealth-core')).to_contain_text('Rp 14.925.000')
 snapshot('deposit')
 for width in [360,390,412,1440]:
  p.emulate_media(reduced_motion='reduce' if width==412 else 'no-preference')
  p.set_viewport_size({'width':width,'height':900})
  for route in ['Overview','Wealth','Savings Goals','Savings Circle']:
   visit(route)
   if route=='Savings Goals':expand('House')
   snapshot(str(width)+'-'+route.replace(' ',''))
  if width==1440:
   button('Collapse sidebar').click()
   button('Expand sidebar').click()
 assert not errors,errors
 print('Synthetic cash, claims, goals, valuations, settlement, terms and responsive routes passed.')

 p.set_viewport_size({'width':390,'height':844})
 visit('Savings Goals')
 expand('House')
 button('Move goal cash').click()
 save({'Movement':'transfer','Destination':'Operating','Cash account':'House bank','Amount (Rp)':'1000000'})
 button('Move goal cash').click()
 save({'Movement':'expense','Category':'Bills','Cash account':'Operating','Amount (Rp)':'100000'})
 button('Move goal cash').click()
 save({'Movement':'refund','Category':'Bills','Cash account':'Operating','Amount (Rp)':'100000'})
 visit('Savings Circle')
 expand('Circle A')
 button('Record contribution').click()
 save({'Cash account':'Operating','Amount (Rp)':'500000'})
 visit('Wealth')
 expand('Term')
 p.get_by_text('Green Bank',exact=False).first.scroll_into_view_if_needed()
 p.wait_for_timeout(400)
 snapshot('deposit-terms')
 button('Sell or redeem').click()
 save({'Cash account':'Operating','Fraction of original stake':'1','Net sale proceeds (Rp)':'14925000','Included fees (Rp)':'75000','Included taxes (Rp)':'0'})
 p.locator('summary').filter(has_text='pending').click()
 button('Confirm settlement').click()
 save({})
 p.reload()
 expect(p.locator('.wealth-core')).to_contain_text('Rp 14.925.000')
 assert not errors,errors
 print('Goal cash transfer, spend, refund, contribution and early redemption passed')
