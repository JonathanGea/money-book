"""Disposable synthetic server only. Run tests/wealth-ui-server.py PORT before this test."""
from playwright.sync_api import sync_playwright,expect
from pathlib import Path
from uuid import uuid4
import sys
url='http://127.0.0.1:'+sys.argv[1]
out=Path('artifacts/phase4')
out.mkdir(exist_ok=True,parents=True)
today='2026-12-30'
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 errors=[]
 def page(width):
  global p
  p=b.new_page(viewport={'width':width,'height':844},has_touch=width<600,is_mobile=width<600,reduced_motion='no-preference' if width==390 else 'reduce')
  p.set_default_timeout(30000)
  p.on('pageerror',lambda e:errors.append(str(e)))
 def visit(name):
  p.goto(url+'/#'+name.replace(' ','%20'))
  expect(p.get_by_role('heading',level=1,name=name,exact=True)).to_be_visible(timeout=20000)
 def shot(node,name):
  node.evaluate("el=>window.scrollTo(0,el.getBoundingClientRect().top+scrollY-80)")
  p.wait_for_timeout(250)
  assert p.evaluate('document.documentElement.scrollWidth<=innerWidth'),name
  p.screenshot(path=out/(name+'.png'),animations='disabled')
  assert not errors,errors
  print(name,flush=True)
 def post(route,**data):
  r=p.request.post(url+'/api/'+route,data=data)
  assert r.ok and not r.json().get('error'),r.text()
 def get(path):return p.request.get(url+'/api/'+path).json()
 def wealth(action,**kw):post('wealth',ref=str(uuid4()),action=action,**kw)
 def summary(name):p.locator('summary').filter(has_text=name).first.click()
 def button(name):return p.get_by_role('button',name=name,exact=True).first
 def field(name):return p.get_by_label(name,exact=True).first
 page(390)
 assert get('health')['demo']
 if len(sys.argv)==2:
  assert not get('wealth')['holdings'] and not get('transactions')
  for id,kind in [('Bank','bank'),('Other','bank'),('Stock','investment')]:
   post('accounts',id=id,name=id,kind=kind)
  for account,amount in [('Bank','12000000'),('Other','28000000')]:
   post('openings',account=account,date='2026-11-01',amount=amount)
  wealth('instrument',account='Stock',instrument='share',quantity_mode='units',liquidity='sale')
  wealth('buy',account='Stock',cash='Other',date='2026-11-30',quantity='100',amount='10000000')
  post('valuations',account='Stock',date='2026-11-30',value='10000000',unit_price='100000',units='100',verified=True)
  for kind,day,amount,extra in [('income',15,'9700000',{'to':'Other'}),('expense',20,'7100000',{'from':'Other','category':'bills'}),('refund',21,'100000',{'to':'Other','category':'bills'}),('transfer',25,'2000000',{'from':'Other','to':'Bank'}),('dividend',26,'300000',{'to':'Other','asset_account':'Stock','taxes':'10000'})]:
   post('transactions',ref=str(uuid4()),kind=kind,date='2026-12-'+str(day),amount=amount,**extra)
  wealth('goal',goal='urgent',name='Emergency',target='3000000',due='2027-01-31',emergency=True)
  wealth('goal',goal='normal',name='Regular',target='2000000',due='2027-01-31')
  for day,title,amount,key in [(25,'Salary','5000000','salary'),(26,'Bill','-1500000','bill:fixture'),(27,'Bonus','8000000','bonus')]:
   post('forecast',title=title,date='2027-01-'+str(day),optional=day==27,amount=amount,reserve_key=key)
 if len(sys.argv)==2 or sys.argv[2]=='price':
  visit('Wealth');summary('Stock')
  button('Add valuation').click()
  for k,v in [('Current value (Rp)','8000000'),('Observed units','100'),('Observed unit price (Rp)','80000')]:field(k).fill(v)
  field('Verified against statement').check();button('Save').click()
  expect(p.locator('dialog.wealth-sheet')).not_to_be_visible(timeout=20000)
  summary('Valuation & contract history');summary('2026-12-30 · Valuation')
  expect(p.locator('.wealth-core')).to_contain_text('80000')
  shot(p.locator('.wealth-core .phase').first,'price')
 if len(sys.argv)==2 or sys.argv[2] in ('price','bridge'):
  visit('Dashboard');bridge=p.locator('.bridge')
  p.get_by_label('Wealth basis').select_option('nominal')
  expect(bridge).to_contain_text('Rp 41.000.000',timeout=20000)
  expect(bridge).to_contain_text('Rp 40.000.000')
  seg=bridge.locator('.segment').filter(has_text='Unrealized')
  seg.tap();expect(seg.locator('small')).to_be_visible();seg.press('Escape')
  shot(bridge,'bridge')
  visit('Accounts');p.locator('.account-main').filter(has_text='Bank').first.click();p.get_by_label('Balance Check Bank',exact=True).click()
  summary('Add observation')
  field('As of').fill('2026-12-15');field('Observed (Rp)').fill('11950000')
  field('Reference').fill('Synthetic bank statement 15');field('Verified observation').check()
  button('Save observation').click()
  recon=p.locator('details.recon[open]')
  expect(recon).to_contain_text('review',timeout=20000)
  expect(recon).to_contain_text('50.000')
  shot(recon,'variance')
  summary('Verified correction')
  field('Posting date').fill('2026-12-15');field('Amount (Rp)').fill('50000')
  recon.locator('form').last.locator('select').last.select_option('bills')
  field('Reason').fill('Missing service charge');field('Evidence').fill('Synthetic statement 15, debit line 17')
  field('I verified this journal').check();button('Post correction').click()
  expect(recon).to_contain_text('· reconciled',timeout=20000)
  shot(recon,'corrected')
  summary('Verified correction')
  recon.locator('form').last.locator('select').first.select_option('reverse')
  field('Original date').fill('2026-12-15')
  recon.locator('form').last.locator('select').last.select_option(index=1)
  field('Posting date').fill(today)
  field('Reason').fill('Bank cancellation');field('Evidence').fill('Synthetic statement 30, cancellation line 22')
  field('I verified this journal').check();button('Post reversal').click()
  expect(recon).to_contain_text('reverse #',timeout=20000)
  assert get('reconciliation/Bank')['observations'][0]['variance']=='0'
 if len(sys.argv)==2 or sys.argv[2] in ('price','bridge','plan'):
  visit('Forecast')
  plan=p.locator('.planner')
  for value in ['3.500.000','1.500.000','500.000 / Rp 2.000.000']:expect(plan).to_contain_text(value,timeout=20000)
  summary('Optional income');expect(plan).to_contain_text('8.000.000')
  shot(plan,'competition')
  summary('Compare scenarios')
  plan.get_by_label('Future target (Rp)').last.fill('500000')
  button('Run what-if').click()
  expect(plan).to_contain_text('Unsaved',timeout=20000)
  expect(plan).not_to_contain_text('First funding gap')
  button('Reset scenario').click()
  wealth('goal',goal='price',name='Home price',target='500000000',due='2031-12-30')
 if len(sys.argv)==2 or sys.argv[2] in ('price','bridge','plan','power'):
  visit('Savings Goals');p.reload();summary('Home price');button('Edit assumptions').click()
  p.locator('.planner select').first.select_option('today_price')
  field('Annual growth ratio').fill('0.04');button('Save assumptions').click()
  expect(p.locator('.wealth-core')).to_contain_text('608.326.451',timeout=30000)
  p.reload();summary('Home price')
  expect(p.locator('.wealth-core')).to_contain_text('608.326.451',timeout=30000)
  shot(p.locator('.inside .planner:visible').first,'purchasing-power')
 if len(sys.argv)==2 or sys.argv[2] in ('price','bridge','plan','power','food'):
  for id,name,parent in [('FOOD','Food & Beverage',None),('MEAL','Meals','FOOD')]:
   post('categories',id=id,name=name,parent=parent,effective='2026-12-01')
  post('budgets',category='MEAL',amount='2000000',effective='2026-12-01',mode='daily')
  visit('Transactions');p.reload()
  def choose(k,v):
   p.locator('.modal:visible .choice-field').filter(has=p.get_by_text(k,exact=True)).get_by_role('combobox').click()
   p.locator('.choice-popover:popover-open [data-value="'+v+'"]').click()
  for kind,category,value in [('expense','FDLY','75000'),('refund','FDLY','25000'),('expense','MEAL','20000')]:
   button('Quick add').click()
   if kind=='refund':choose('Type',kind)
   field('Amount (IDR)').fill(value)
   choose('To account' if kind=='refund' else 'From account','Other');choose('Category',category)
   field('Description').fill(category+kind)
   button('Save transaction').click();expect(button('Save transaction')).not_to_be_visible(timeout=20000)
  visit('Monthly Budget')
  pool=p.locator('.pool')
  expect(pool).to_contain_text('50.000')
  expect(pool).to_contain_text('20.000')
  expect(p.locator('.budget-row').filter(has_text='Meals')).to_contain_text('70.000')
  shot(p.locator('.routine-categories'),'pool')
  pool.get_by_text('Food Delivery',exact=False).click()
  expect(button('FDLYexpense')).to_be_visible();expect(button('FDLYrefund')).to_be_visible()
  expect(button('MEALexpense')).not_to_be_visible()
  button('FDLYexpense').click();button('Edit').click();field('Description').fill('Delivery updated')
  button('Save transaction').click();expect(button('Delivery updated')).to_be_visible(timeout=20000)
 for width in [360,390,412,1440]:
  page(width)
  for name,selector in [('Dashboard','.bridge'),('Accounts','.recon[open]'),('Wealth','.wealth-core'),('Savings Goals','.inside .planner:visible'),('Forecast','.planner'),('Monthly Budget','.routine-categories')]:
   visit(name)
   if name=='Accounts':p.locator('.account-main').filter(has_text='Bank').first.click();p.get_by_label('Balance Check Bank',exact=True).click()
   if name=='Wealth':summary('Stock')
   if name=='Savings Goals':summary('Home price')
   if name=='Dashboard':
    seg=p.locator('.bridge .segment').first
    if width==1440:seg.hover();expect(seg.locator('small')).to_be_visible()
    seg.focus();seg.press('Enter');expect(seg.locator('small')).to_be_visible()
   if name in ['Forecast','Savings Goals']:expect(p.locator(selector).first).to_contain_text('Priority',timeout=30000)
   shot(p.locator(selector).first,str(width)+'-'+name)
  p.close()
 assert not errors,errors
 page(390)
 visit('Wealth');summary('Stock')
 button('Sell or redeem').click()
 summary('Exit breakdown')
 field('commission').fill('50000')
 field('Cash account').select_option('Other')
 for k,v in [('Units','40'),('Net sale proceeds (Rp)','5000000'),('Included fees (Rp)','50000'),('Included taxes (Rp)','0')]:field(k).fill(v)
 button('Save').click()
 expect(p.locator('dialog.wealth-sheet')).not_to_be_visible(timeout=30000)
 expect(p.locator('.wealth-core')).to_contain_text('25%')
 expect(p.locator('.wealth-core')).to_contain_text('post trade')
 summary('Date unknown')
 expect(p.locator('.wealth-core')).to_contain_text('commission')
 shot(button('Confirm settlement'),'fees')
 button('Confirm settlement').click();button('Save').click()
 expect(p.locator('dialog.wealth-sheet')).not_to_be_visible(timeout=30000)
 p.reload();summary('Stock')
 r=get('wealth')
 assert r['settlements'][0]['settledOn']==today
 assert r['settlements'][0]['exitBreakdown']=={'commission':'50000'}
 assert float(r['holdings'][0]['realizedPct'])==25
 assert not errors,errors
 print('Phase 4 browser checks passed',flush=True)
