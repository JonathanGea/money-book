"""Owner-gated four-cutoff smoke and interactive regression suite."""
from playwright.sync_api import sync_playwright,expect
from pathlib import Path
from decimal import Decimal, ROUND_HALF_UP
import sys,json
root=Path(sys.argv[1])
out=root/'ui'
out.mkdir(exist_ok=True)
origin='http://localhost:3000'
audits=json.loads((root/'audit.json').read_text())+json.loads((root/'edge-2027-07-15.json').read_text())
by_date={r['cutoff']:r for r in audits}
dates=sorted(by_date)
def money(value):
 s=f"{Decimal(value).quantize(Decimal('.01'),rounding=ROUND_HALF_UP):,.2f}".rstrip('0').rstrip('.')
 return s.translate(str.maketrans(',.','.,'))
expect.set_options(timeout=20000)
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 ctx=b.new_context()
 dashboard=ctx.new_page()
 dashboard.goto(origin,timeout=150000)
 expect(dashboard.get_by_label('Simulation as of')).to_be_visible()
 expect(dashboard.get_by_label('Access token')).to_have_count(0)
 assert ctx.request.get(origin+'/login').status==404
 assert not ctx.cookies()
 for date in dates:
  response=ctx.request.get(origin+'/api/overview',headers={'X-Moneybook-As-Of':date})
  assert response.status==200
  data=response.json()
  assert data['today']==date
  reference=by_date[date]['wealth']
  for key in ['netWorth','portfolio','protectedFunds','cash']:
   assert data['wealth'][key]==reference[key],(date,key)
 assert ctx.request.post(origin+'/api/transactions',data={}).status==403
 print('Dashboard without app login, four snapshots, manifest and write protection passed',flush=True)
 for w in map(int,sys.argv[2:] or [390,360,412,1440]):
  mobile=w<500
  c=b.new_context(storage_state=ctx.storage_state(),viewport={'width':w,'height':844 if mobile else 950},is_mobile=mobile,has_touch=mobile,reduced_motion='reduce' if w in (360,412) else 'no-preference')
  p=c.new_page()
  p.set_default_timeout(18000)
  errors=[]
  p.on('pageerror',lambda e:errors.append(str(e)))
  def click(x): x.tap() if mobile else x.click()
  def button(name):return p.get_by_role('button',name=name,exact=True)
  def go(name):
   p.goto(origin+'/#'+name.replace(' ','%20'))
   expect(p.locator('h1')).to_have_text(name)
  def snap(name):
   p.wait_for_timeout(200)
   assert p.evaluate('document.documentElement.scrollWidth<=innerWidth'),(w,name)
   p.screenshot(path=out/f'{w}-{name}.png',animations='disabled')
  def contains(value):expect(p.locator('.route-content')).to_contain_text(money(value))
  def date_to(date):
   picker=p.get_by_label('Simulation as of')
   if picker.input_value()!=date:
    with p.expect_navigation(wait_until='domcontentloaded'):
     picker.select_option(date)
    expect(picker).to_have_value(date)
   print(w,date,flush=True)
  go('Overview')
  date_to(dates[0])
  first=by_date[dates[0]]
  contains(first['wealth']['cash']['spendable'])
  button('View breakdown').press('Space')
  expect(p.locator('#cash-breakdown')).to_have_attribute('aria-hidden','false')
  snap('home')
  button('Hide breakdown').press('Enter')
  if mobile:
   click(button('More'))
   click(p.locator('dialog[open]').get_by_role('button',name='Forecast'))
  else:
   click(button('Collapse sidebar'))
   click(button('Expand sidebar'))
   click(button('Forecast'))
  expect(p.locator('h1')).to_have_text('Forecast')
  base=first['forecasts']['false']
  plus=first['forecasts']['true']
  low=min(base.values(),key=lambda r: Decimal(r['low']))
  contains(low['low'])
  contains(base[dates[-1][:7]]['closing'])
  expect(p.locator('.outlook')).to_contain_text('24 Oct 2027')
  snap('base')
  graph=p.locator('.forecast-report .line-chart')
  graph.press('Home')
  expect(graph).to_contain_text(money(first['cash']))
  graph.press('End')
  expect(graph).to_contain_text(money(base[dates[-1][:7]]['closing']))
  graph.press('Escape')
  click(p.get_by_label('Include optional income or expenses'))
  contains(plus[dates[-1][:7]]['closing'])
  snap('optional')
  click(button('Through year'))
  click(button(dates[0][:4]))
  expect(p.locator('.outlook')).to_contain_text('Recorded close')
  click(button('Through year'))
  click(button(dates[-1][:4]))
  go('Monthly Budget')
  date_to(dates[1])
  expect(p.locator('.pool')).to_contain_text('Direct Meals')
  expect(p.locator('.pool')).to_contain_text('Food Delivery')
  jan=by_date[dates[1]]['periods'][dates[1][:7]]
  for row in jan['subcategories']:
   if row['category'] in ['FDLY','MEAL']:expect(p.locator('.pool')).to_contain_text(money(row['spent']))
  p.locator('.pool').scroll_into_view_if_needed()
  snap('meals')
  click(p.locator('.pool button').last)
  expect(p.locator('h1')).to_have_text('Transactions')
  expect(p.locator('.ledger-row').first).to_be_visible()
  snap('filtered')
  go('Events')
  snap('events')
  go('Annual Budget')
  snap('annual')
  go('Wealth')
  date_to(dates[2])
  contains(by_date[dates[2]]['wealth']['portfolio']['unsettledProceeds'])
  snap('pending')
  for route in ['Savings Goals','Savings Circle','Receivables','Accounts']:
   go(route)
   snap('mid-'+route)
  statement=p.locator('.statements')
  expect(statement).to_contain_text('Provisional')
  expect(statement).to_contain_text('Unbilled')
  statement.scroll_into_view_if_needed()
  snap('statement')
  click(p.locator('.account-main').filter(has_text='Everyday Credit Card'))
  expect(p.locator('.account-sheet')).to_be_visible()
  click(p.locator('.recon summary').first)
  snap('card')
  p.keyboard.press('Escape')
  go('Dashboard')
  date_to(dates[-1])
  end=by_date[dates[-1]]
  contains(end['cash'])
  contains(end['debt'])
  snap('insights')
  click(p.locator('[data-chart-month]').first)
  snap('month')
  go('Overview')
  contains(end['wealth']['netWorth']['conservative'])
  contains(end['wealth']['cash']['spendable'])
  snap('closing')
  for route,key in [('Wealth','portfolio'),('Savings Goals','protectedFunds'),('Savings Circle','netWorth')]:
   go(route)
   data=end['wealth'][key]
   contains(data.get('currentValue',data.get('nominal')))
   snap('end-'+route)
   if route=='Wealth':
    first_holding=p.locator('.holding-summary').first
    first_holding.press('Enter')
    expect(p.locator('.book details[open] .inside').first).to_be_visible()
    snap('holding')
   if route=='Savings Goals':
    click(p.locator('summary').filter(has_text='General Portfolio').first)
    snap('general')
  go('Forecast')
  expect(p.locator('.outlook')).to_contain_text('Recorded close')
  contains(end['cash'])
  snap('actual')
  expect(button('Add schedule')).to_have_count(0)
  p.reload()
  expect(p.get_by_label('Simulation as of')).to_have_value(dates[-1])
  go('Transactions')
  expect(p.locator('.ledger-row')).to_have_count(50)
  click(button('Next'))
  expect(p.locator('.route-content')).to_contain_text('51–100')
  click(button('Previous'))
  search=p.get_by_role('searchbox',name='Search',exact=True)
  search.fill('Monthly salary')
  expect(p.locator('.ledger-row')).to_have_count(13)
  snap('salary')
  search.fill('zzznomatch')
  expect(p.locator('.ledger-row')).to_have_count(0)
  snap('no-results')
  go('Settings')
  field=p.get_by_label('Find category')
  field.focus()
  snap('search')
  assert field.evaluate('e=>getComputedStyle(e).outlineStyle==="none"')
  click(p.locator('.category-search ~ .activity .edit-action').first)
  check=p.locator('dialog[open] input[type=checkbox]').first
  check.press('Space')
  expect(p.locator('dialog[open] .submit')).to_be_disabled()
  snap('editor')
  p.keyboard.press('Escape')
  expect(p.locator('dialog[open]')).to_have_count(0)
  go('Guide')
  p.get_by_label('Search Guide').fill('THR')
  flow=p.locator('details[data-page-name=Forecast]').first
  flow.locator('summary').first.press('Enter')
  expect(flow.locator('ol').first).to_be_visible()
  snap('guide')
  click(flow.get_by_role('button',name='Open Forecast'))
  expect(p.locator('h1')).to_have_text('Forecast')
  assert not errors,errors
  print(w,'PASS',flush=True)
  c.close()
