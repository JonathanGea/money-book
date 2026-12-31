"""Disposable tests/wealth-ui-server.py only."""
from playwright.sync_api import sync_playwright, expect
from uuid import uuid4
import sys
root='http://127.0.0.1:'+sys.argv[1]
expect.set_options(timeout=16000)
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 p=b.new_page(viewport=dict(width=390,height=844),is_mobile=True,has_touch=True)
 errors=[]
 p.on('pageerror',lambda e:errors.append(str(e)))
 def get(path):return p.request.get(root+'/api/'+path).json()
 assert get('health')['demo'] and get('overview')['today']=='2026-12-30'
 def post(path,**data):
  res=p.request.post(root+'/api/'+path,data=data)
  assert res.ok,res.text()
  return res.json()
 def wealth(action,**data):return post('wealth',ref=str(uuid4()),action=action,**data)
 def visit(name):
  p.goto('about:blank')
  p.goto(root+'/#'+name.replace(' ','%20'))
  expect(p.get_by_role('heading',level=1,name=name,exact=True)).to_be_visible()
 def shot(name,node):
  node.scroll_into_view_if_needed()
  p.wait_for_timeout(280)
  assert not errors,errors
  assert p.evaluate('document.documentElement.scrollWidth<=innerWidth')
  p.screenshot(path='artifacts/refine/'+name+'.png')
  print(name,flush=True)
 def summary(name):p.locator('summary').filter(has_text=name).first.click()
 def btn(name):return p.get_by_role('button',name=name,exact=True)
 def field(name):return p.get_by_label(name,exact=True)
 if len(sys.argv)==2:
  assert not get('overview')['accounts']
  for goal,target in [('Priority','3000000'),('Second','2000000')]:
   wealth('goal',goal=goal,name=goal,target=target,due='2027-01-31',emergency=goal=='Priority')
  for day,title,amount,key in [(25,'Salary','5000000','salary'),(26,'Bill','-1500000','bill:fixture'),(27,'THR','2000000','bonus')]:
   post('forecast',title=title,date='2027-01-'+str(day),optional=day==27,amount=amount,reserve_key=key)
 if len(sys.argv)==2 or sys.argv[2]=='plan':
  if not get('overview')['accounts']:
   visit('Forecast')
   summary('Optional income')
   p.get_by_label('THR ·').check()
   btn('Compare funding').click()
   row=p.locator('.pair').filter(has_text='Scenario gap').first
   expect(row.locator('b')).to_have_text('Rp 1.500.000')
   shot('zero-opening-limit',row)
   post('accounts',id='bank',name='Bank',kind='bank')
   post('openings',account='bank',date='2026-12-01',amount='2000000')
   p.reload()
  initial=get('transactions')
  for route,date,gap in [('Forecast','2027-01-27','Rp 0'),('Savings Goals','2027-02-02','Rp 1.500.000')]:
   visit(route)
   plan=p.locator('.planner.panel')
   for v in ['5.000.000','3.500.000','1.500.000']:expect(plan).to_contain_text(v)
   summary('Optional income')
   p.get_by_label('THR ·').check()
   field('Expected date').fill(date)
   btn('Compare funding').click()
   gaprow=plan.locator('.pair').filter(has_text='Scenario gap').first
   expect(gaprow.locator('b')).to_have_text(gap)
   expect(plan).to_contain_text('Base gap')
   shot(route.replace(' ','')+'-scenario',plan.locator('details').first)
  assert get('transactions')==initial
  tx=post('transactions',ref='bonus',kind='income',to='bank',amount='2000000',date='2026-12-30')
  ref=get('goals/plan?through=2027-02-05')['optionalIncome'][0]['ref']
  post('forecast',id=ref.split(':')[1],title='THR',date='2027-01-27',optional=True,amount='2000000',reserve_key='bonus',settled_by=tx['id'])
  visit('Forecast');summary('Optional income')
  expect(p.get_by_label('THR ·')).to_be_disabled()
  shot('linked',p.get_by_text('Actual linked · Excluded'))
 if len(sys.argv)==2 or sys.argv[2] in ('plan','setup'):
  for name in ['Safe','Blocked','Other','Other2']:post('accounts',id=name,name=name,kind='bank')
  for name,to in [('Safe','Other'),('Blocked','Other2')]:
   post('openings',account=name,amount='6000000',date='2026-12-01')
   wealth('allocation',goal='Priority',account=name,date='2026-12-02',quantity='3000000',direction='reserve')
   wealth('goal_cash',goal='Priority',kind='transfer',cash=name,account=to,date='2026-12-03',amount='3000000')
  post('transactions',ref='later',kind='expense',amount='50000',date='2026-12-10',category='bills',**{'from':'Blocked'})
 for name in ['Blocked','Safe']:
  visit('Accounts')
  before=get('transactions')
  p.locator('.account-main').filter(has_text=name).first.click()
  summary('Balance Check');summary('Verified correction')
  def fill():
   p.locator('.recon form').last.locator('select').first.select_option('managed')
   field('Original date').fill('2026-12-03')
   p.get_by_label('Original journal').select_option(index=1)
   field('Reason').fill('Canceled transfer')
   field('Evidence').fill('Synthetic bank return 10')
   field('I verified this journal').check()
  fill();btn('Cancel reversal').click();assert get('transactions')==before
  fill();btn('Reverse goal transfer').click()
  if name=='Blocked':
   error=p.locator('.recon [role=alert]')
   expect(error).to_contain_text('later cash activity')
   assert get('transactions')==before
   shot('blocked',error)
  else:
   record=p.locator('.recon p').filter(has_text='Original #')
   expect(record).to_contain_text('Synthetic bank return 10')
   assert len(get('transactions'))==len(before)+1
   shot('reversal',record)
