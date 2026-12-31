<script lang="ts">
 import ChartWash from './ChartWash.svelte';
 import Icon from './Icon.svelte';

 type Point={day:number,total:bigint,change:bigint,allowance:bigint|null};
 let {points,plan,month,days,budget,format,scale,compareInitially=false}:{
  points:Point[],plan:{day:number,allowance:bigint}[],month:string,days:number,budget:bigint,format:(value:bigint)=>string,
  scale:bigint,compareInitially?:boolean
 }=$props();
 const short=new Intl.DateTimeFormat('en',{month:'short',timeZone:'UTC'});
 const name=$derived(short.format(new Date(month+'-01T00:00Z')));
 const year=$derived(month.slice(0,4));
 let width=$state(350), range=$state(0), compare=$state<boolean|null>(null);
 let active=$state<number|null>(null);
 const showPlan=$derived((compare??compareInitially)&&budget>0n&&points.some(p=>p.allowance!==null));
 const last=$derived(points[points.length-1]);
 const visible=$derived(range?points.slice(-range):points);
 const first=$derived(visible[0].day);
 const end=$derived(showPlan&&!range?days:last.day);
 const focus=$derived(visible.find(p=>p.day===active));
 const current=$derived(focus??last);
 const deltaDays=$derived(focus?1:Math.min(range||7,points.length));
 const delta=$derived(focus?focus.change:points.slice(-deltaDays).reduce((v,p)=>v+p.change,0n));
 const remaining=$derived(budget-last.total);
 const pxValue=(v:bigint)=>Number(v)/Number(scale);
 const targets=$derived(showPlan?plan.filter(p=>p.day>=first&&p.day<=end):[]);
 const values=$derived([...visible.map(p=>pxValue(p.total)),...targets.map(p=>pxValue(p.allowance))]);
 const height=$derived(width>=500?245:204);
 const plotBottom=$derived(height-38);
 const top=16;
 // Keep a zero baseline for the month, with a closer view for shorter ranges.
 const axis=$derived.by(()=>{
  const max=Math.max(...values),min=Math.min(...values);
  const zoom=range&&max-min>Math.max(Math.abs(max),Math.abs(min))*.06;
  const lo=zoom?min:Math.min(0,min);
  return {lo,hi:Math.max(lo+.01,zoom?max:Math.max(0,max))};
 });
 const x=(day:number)=>width*(first===end ? .5 : (day-first)/(end-first));
 const dateX=(day:number)=>Math.max(28,Math.min(width-28,x(day)));
 const y=(value:number)=>top+(axis.hi-value)/(axis.hi-axis.lo)*(plotBottom-top-12);
 const position=(p:Point)=>x(p.day)+','+y(pxValue(p.total));
 const actualPath=$derived('M'+visible.map(position).join(' L'));
 const planPath=$derived.by(()=>{
  let path='',previous=0;
  for(const p of targets){
   path+=(path&&previous===p.day-1?' L':' M')+x(p.day)+','+y(pxValue(p.allowance));
   previous=p.day;
  }
  return path;
 });
 const dates=$derived.by(()=>{
  const steps=Math.min(end-first,range===7&&width>=345?6:width<320?3:4);
  return Array.from({length:steps+1},(_,i)=>Math.round(first+(end-first)*i/(steps||1)));
 });
 const cy=$derived(y(pxValue(current.total)));
 // Keep the focus halo inside the viewport while the path runs edge to edge.
 const cx=$derived(Math.max(11,Math.min(width-11,x(current.day))));
 let tipWidth=$state(135),tipHeight=$state(60);
 // Keep both markers exposed. Rising lines leave room above-left or below-right.
 const tip=$derived.by(()=>{
  const planY=showPlan&&current.allowance!==null?y(pxValue(current.allowance)):cy;
  const upper=Math.min(cy,planY),lower=Math.max(cy,planY);
  const leftRoom=cx>=tipWidth+24;
  const rightRoom=width-cx>=tipWidth+24;
  const leftSide=leftRoom&&(!rightRoom||upper>plotBottom/2);
  const offset=leftSide?cx-12-tipWidth:rightRoom?cx+12:cx-tipWidth/2;
  const left=Math.max(12,Math.min(width-12-tipWidth,offset));
  let top=upper-13-tipHeight;
  if(leftRoom||rightRoom){
   top=leftSide?upper-tipHeight+4:lower-4;
  }else if(top<0&&lower+tipHeight+13<=plotBottom){
   top=lower+13;
  }else if(top<0&&showPlan){
   top=cy>plotBottom/2?cy-tipHeight-13:cy+13;
  }
  return {left,top:Math.max(0,Math.min(plotBottom-tipHeight,top))};
 });
 const description=$derived(name+' '+current.day+', spent '+format(current.total)+', daily change '+format(current.change)
   +(showPlan&&current.allowance!==null?', allowance '+format(current.allowance):''));
 function select(event:PointerEvent){
  const bounds=(event.currentTarget as HTMLElement).getBoundingClientRect();
  const ratio=(event.clientX-bounds.left)/bounds.width;
  active=Math.max(first,Math.min(last.day,Math.round(first+ratio*(end-first))));
 }
 function key(event:KeyboardEvent){
  const change:Record<string,number>={ArrowUp:1,ArrowRight:1,ArrowLeft:-1,ArrowDown:-1};
  if(event.key==='Escape')active=null;
  else if(event.key==='Home')active=first;
  else if(event.key==='End')active=last.day;
  else if(change[event.key])active=Math.min(last.day,Math.max(first,current.day+change[event.key]));
  else return;
  event.preventDefault();
 }
</script>

<div class="pace">
 <div class="pace-head">
  <h2>{compareInitially?'Daily pace':'Spending pace'}</h2>
  <span><Icon name="calendar" size={16}/>{name} {year}</span>
 </div>
 <div class="figures">
  <div class="primary-total"><span>Daily budget spent</span><strong>{format(last.total)}</strong></div>
  <div class={{over:remaining<0n}}><span>{remaining<0n?'Over budget':'Remaining'}</span><strong>{format(remaining<0n?-remaining:remaining)}</strong></div>
 </div>
 <div class="delta">
  {#if delta!==0n}
   <svg width="17" height="17" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
    <path d={delta>0n?'M3 15 8 10l3 3 6-8M11 5h6v6':'M3 5l5 5 3-3 6 8m-6 0h6V9'}/>
   </svg>
   <b>{delta>0n?'+':'−'}{format(delta>0n?delta:-delta)}</b>
  {:else}<b>No change</b>{/if}
  <span>{focus||deltaDays===1?'on '+name+' '+current.day:'over '+deltaDays+' days to '+name+' '+last.day}</span>
 </div>
 <div class="plot chart-bleed" bind:clientWidth={width} role="slider" aria-label="Cumulative spending in daily budget categories" tabindex="0"
  aria-valuemin={first} aria-valuemax={last.day} aria-valuenow={current.day} aria-valuetext={description}
  onkeydown={key} onfocus={()=>active??=last.day} onblur={()=>active=null}
  onpointerdown={select} onpointermove={select} onpointercancel={()=>active=null}
  onpointerleave={e=>{if(e.pointerType==='mouse')active=null}}>
  <svg width="100%" {height} viewBox={'0 0 '+width+' '+height} aria-hidden="true">
   {#if visible.length>1}
    <ChartWash path={actualPath} from={x(first)} to={x(last.day)} floor={plotBottom} color="var(--brand)"/>
   {/if}
   {#if showPlan&&planPath}<path class="plan" d={planPath}/>{/if}
   <path d={actualPath} class="trend chart-stroke"/>
   {#if focus}
    <line class="guide" x1="0" x2={width} y1={cy} y2={cy}/>
    {#if showPlan&&current.allowance!==null}
     <circle cx={cx} cy={y(pxValue(current.allowance))} r="4" fill="var(--chart-benchmark)" stroke="var(--surface)" stroke-width="1.5"/>
    {/if}
   {/if}
   {#if focus||visible.length===1||last.day!==end}
   <circle cx={cx} cy={cy} r={focus?11:9} fill="var(--brand)" opacity=".13"/>
   <circle cx={cx} cy={cy} r={focus?5.4:4.6} fill="var(--brand)" stroke="var(--surface)" stroke-width="2"/>
   {/if}
   {#each dates as d}
    {#if Math.abs(dateX(d)-dateX(current.day))>29}<text x={dateX(d)} y={height-10} text-anchor="middle">{d}</text>{/if}
   {/each}
   <rect x={dateX(current.day)-14} y={height-27} width="28" height="24" rx="8" fill="var(--brand)"/>
   <text class="day" x={dateX(current.day)} y={height-10} text-anchor="middle">{current.day}</text>
  </svg>
  {#if focus}
   <div class="pace-tip chart-tip" aria-hidden="true" bind:offsetWidth={tipWidth} bind:offsetHeight={tipHeight} style:left={tip.left+'px'} style:top={tip.top+'px'}>
    <span>{name} {current.day} · Spent</span>
    <strong>{format(current.total)}</strong>
    {#if showPlan&&current.allowance!==null}<span>Allowance {format(current.allowance)}</span>{/if}
   </div>
  {/if}
 </div>
 <div class="tools">
  <div class="ranges" role="group" aria-label="Days shown">
   {#each [7,14,0] as d}
    <button type="button" disabled={d>0&&points.length<=d} aria-pressed={range===d} onclick={()=>{range=d;active=null}}>{d?d+'D':'Month'}</button>
   {/each}
  </div>
  {#if budget>0n&&points.some(p=>p.allowance!==null)}
   <button type="button" class="compare" title="Compare spending with the cumulative daily allowance" aria-pressed={showPlan} onclick={()=>{compare=!showPlan;active=null}}>
    <i aria-hidden="true"></i>Allowance
   </button>
  {/if}
 </div>
 {#if showPlan&&current.allowance!==null}
  <p class={["gap-note",{over:current.total>current.allowance}]}>
   {#if current.total===current.allowance}On pace{:else}<b>{format(current.total>current.allowance?current.total-current.allowance:current.allowance-current.total)}</b> {current.total>current.allowance?'over':'under'} allowance{/if} · {name} {current.day}
  </p>
 {/if}
</div>
<style>
 .pace{min-width:0;container-type:inline-size;font-variant-numeric:tabular-nums}
 .pace-head,.figures,.tools,.delta,.pace-head span,.ranges,.compare{display:flex;align-items:center}
 .pace-head,.figures,.tools{justify-content:space-between;gap:8px}
 .pace-head h2{font:730 21px/1.25 var(--font-display);letter-spacing:-.035em}
 .pace-head span{gap:6px;color:var(--muted);font-size:13px;font-weight:600}
 .figures{margin-top:18px;align-items:baseline;flex-wrap:wrap}
 .figures>div{display:flex;flex-direction:column;gap:4px;max-width:100%}
 .figures>div+div{margin-left:auto;text-align:right}
 .figures span{font-weight:550;color:var(--muted);font-size:13px}
 .figures strong{font:680 clamp(17px,5cqw,23px)/1.2 var(--font-display);letter-spacing:-.035em;overflow-wrap:anywhere}
 .primary-total strong{font-size:clamp(26px,8cqw,36px);letter-spacing:-.045em;font-weight:740}
 .delta{margin:6px 0 8px;gap:5px;font-size:13px;color:var(--brand-deep);flex-wrap:wrap}
 .delta b{font-weight:680;overflow-wrap:anywhere}
 .delta span{color:var(--muted)}
 .plot text{font:520 12px var(--font-body);fill:var(--muted)}
 .plot .day{font-weight:700;fill:var(--white)}
 .trend,.plan{fill:none;stroke-linecap:round;stroke-linejoin:round}
 .trend{color:var(--brand);stroke:currentColor}
 .plan{stroke:var(--chart-benchmark);stroke-width:1.8;stroke-dasharray:5 5}
 .guide{stroke:var(--brand);stroke-width:1;stroke-opacity:.5;stroke-dasharray:3 4}
 .tools{margin-top:10px;flex-wrap:wrap}
 .ranges{gap:2px;padding:2px;border-radius:11px;background:var(--paper)}
 .pace button{min-height:var(--tap);min-width:var(--tap);padding:0 13px;border:0;border-radius:9px;background:transparent;font-size:13px;font-weight:640;line-height:1.2;color:var(--muted);transition:color var(--duration) var(--ease-out),background-color var(--duration) var(--ease-out)}
 .pace button:disabled{color:var(--muted);opacity:.54}
 .ranges button[aria-pressed=true]{background:var(--brand);color:var(--white)}
 .pace .compare{gap:7px;border:1px solid var(--line);color:var(--muted)}
 .compare i{width:17px;height:0;border-top:2px dashed var(--chart-benchmark)}
 .pace .compare[aria-pressed=true]{background:var(--brand-soft);color:var(--brand-deep);border-color:var(--brand-tint)}
 .compare[aria-pressed=true]::after{content:'';width:6px;height:10px;border:solid currentColor;border-width:0 2px 2px 0;transform:rotate(45deg);margin:-3px 1px 0 2px}
 .gap-note{overflow-wrap:anywhere;font-size:13px;margin-top:12px;color:var(--brand-deep)}
 .pace .over,.pace .over span{color:var(--warning)}
 @media(hover:hover){.pace button:enabled[aria-pressed=false]:hover{background:var(--brand-soft);color:var(--brand-deep)}}
 @container(max-width:330px){
  .pace button{padding-inline:7px;font-size:12px}
  .pace-head h2{font-size:18px}
  .pace-head span,.figures span,.delta{font-size:12px}
  .primary-total strong{font-size:24px}
  .figures span{font-size:12px}
  .tools{gap:4px}
  .compare i{width:12px}
 }
 @media(prefers-reduced-motion:reduce){.pace button{transition:none}}
</style>
