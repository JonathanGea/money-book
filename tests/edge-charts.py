"""Check the full-width synthetic forecast and cash flow charts using the running preview."""
from playwright.sync_api import sync_playwright,expect
from pathlib import Path
import sys
out=Path('artifacts/pace')
out.mkdir(exist_ok=True,parents=True)
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path='/usr/bin/chromium')
 for w in map(int,sys.argv[1:] or [390,1440,320,360,412,768,1024]):
  mobile=w<=620
  page=b.new_page(viewport={'width':w,'height':760 if mobile else 900},has_touch=mobile,is_mobile=mobile,reduced_motion='reduce')
  errors=[]
  page.on('pageerror',lambda e:errors.append(str(e)))
  origin='http://127.0.0.1:3000/'
  assert page.request.get(origin+'api/health').json()['demo']
  page.goto(origin+'#Dashboard')
  page.set_default_timeout(10000)
  def frame(name):
   page.wait_for_timeout(100)
   assert page.evaluate('document.documentElement.scrollWidth<=innerWidth'),(w,name)
   page.screenshot(path=out/f'{w}-{name}.png',animations='disabled')
  def center(panel):
   panel.wait_for()
   page.evaluate('document.fonts.ready')
   panel.evaluate('el=>window.scrollTo({top:el.getBoundingClientRect().top+scrollY-80,behavior:"instant"})')
   page.wait_for_timeout(170)
  def edge(chart):
   box=chart.bounding_box()
   panel=chart.locator('xpath=ancestor::section[1]').bounding_box()
   expected=0 if mobile else panel['x']+1
   assert abs(box['x']-expected)<1.1 and abs(box['width']-(w if mobile else panel['width']-2))<1.1,(w,panel,box)
   return box
  def check_line(name):
   graph=page.locator('.line-chart')
   box=edge(graph)
   assert 'drop-shadow' in graph.locator('.chart-stroke').first.evaluate('el=>getComputedStyle(el).filter')
   assert 'Today' in graph.locator('text').all_text_contents()
   assert graph.locator('text').count()<=4
   frame(name)
   for x in (1,box['width']-1,box['width']*.39):
    pt=(box['x']+x,box['y']+box['height']*.45)
    if mobile:page.touchscreen.tap(*pt)
    else:page.mouse.move(*pt)
    tip=graph.locator('.line-readout')
    expect(tip).to_be_visible()
    assert graph.locator('svg circle').evaluate_all("nodes=>nodes.length>0&&nodes.every(c=>c.cx.baseVal.value>=c.r.baseVal.value&&c.cx.baseVal.value+c.r.baseVal.value<=c.ownerSVGElement.viewBox.baseVal.width)")
    expect(tip).to_contain_text('Rp ')
    pos=tip.bounding_box()
    assert box['x']<=pos['x'] and pos['x']+pos['width']<=box['x']+box['width']
   frame(name+'-point')
   graph.press('Home')
   expect(graph.locator('.line-readout')).to_contain_text('Rp 20.214.200')
   graph.press('End')
   expect(graph.locator('.line-readout')).to_contain_text('Rp 27.704.200')
   graph.press('Escape')
   expect(graph.locator('.line-readout')).to_be_empty()
  center(page.locator('.cashflow'))
  edge(page.locator('.monthly-chart'))
  expect(page.locator('.chart-axis')).to_have_count(0)
  frame('bars')
  for label in ['6M','12M','3M']:
   page.get_by_role('button',name=label,exact=True).click()
   expect(page.get_by_role("button",name=label,exact=True)).to_have_attribute("aria-pressed","true")
   # The synthetic ledger starts in October. Earlier months must not appear.
   expect(page.locator(".bar-cluster")).to_have_count(3)
  page.locator('[data-chart-month="2026-11"]').click()
  expect(page.locator('.flow-metrics')).to_contain_text('Rp 2.150.000')
  center(page.locator('.forecast-panel'))
  check_line('cash-outlook')
  page.get_by_role('button',name='Open forecast',exact=False).click()
  center(page.locator('.forecast-report'))
  check_line('forecast')
  page.get_by_role('checkbox',name='Include optional income or expenses').check()
  page.locator('.line-chart').press('End')
  expect(page.locator('.line-readout')).to_contain_text('Rp 28.904.200')
  frame('optional')
  assert not errors,errors
  print(w,'bars, cash outlook and forecast passed',flush=True)
  page.close()
