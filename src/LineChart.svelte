<script lang="ts">
 import ChartWash from './ChartWash.svelte';
 type Point={x:number,y:number,display:string};
 type Series={label:string,color:string,dashed?:boolean,values:Point[]};
 let {title,lines,start,end,labels,pointLabel}:{
  title:string,lines:Series[],start:number,end:number,
  labels:{x:number,label:string}[],pointLabel:(day:number)=>string
 }=$props();

 let width=$state(350),selectedX=$state<number|null>(null);
 let tipWidth=$state(185),tipHeight=$state(84);
 const height=$derived(width>=650?225:190);
 const bottom=$derived(height-38);
 const series=$derived(lines.filter(line=>line.values.length));
 const base=$derived(series.find(line=>!line.dashed)??series[0]);
 const values=$derived(series.flatMap(line=>line.values.map(v=>v.y)));
 const low=$derived(Math.min(...values)),high=$derived(Math.max(...values));
 const spread=$derived(Math.max(high-low,Math.abs(high)*.1,.01));
 const px=(day:number)=>width*(day-start)/Math.max(1,end-start);
 const py=(value:number)=>16+(high-value)/spread*(bottom-32);
 // A scheduled movement changes the projected balance on its own date.
 const path=(line:Series)=>line.values.map((p,i)=>i?'H'+px(p.x)+' V'+py(p.y):'M'+px(p.x)+','+py(p.y)).join(' ');
 const cursor=$derived(selectedX??start);
 const selected=$derived(series.map(line=>({line,point:line.values.findLast(p=>p.x<=cursor)!})));
 // Keep the focus halo inside the viewport while the path runs edge to edge.
 const cx=$derived(Math.max(11,Math.min(width-11,px(cursor))));
 const cy=$derived(py(selected.find(s=>s.line===base)?.point.y??high));
 const info=$derived(pointLabel(cursor)+' '+selected.map(s=>s.line.label+' '+s.point.display).join(', '));
 const tip=$derived.by(()=>{
  const left=Math.max(12,Math.min(width-12-tipWidth,cx<width/2?cx+14:cx-tipWidth-14));
  const side=left>cx+10||left+tipWidth<cx-10;
  const top=side?cy-tipHeight/2:cy>bottom/2?cy-tipHeight-12:cy+12;
  return {left,top:Math.max(0,Math.min(bottom-tipHeight,top))};
 });
 function observe(event:PointerEvent){
  const bounds=(event.currentTarget as HTMLElement).getBoundingClientRect();
  const fraction=Math.max(0,Math.min(1,(event.clientX-bounds.left)/bounds.width));
  selectedX=Math.round(start+fraction*(end-start));
 }
 function keyPoint(event:KeyboardEvent){
  if(!['ArrowDown','ArrowUp','ArrowLeft','ArrowRight','Home','End','Escape'].includes(event.key))return;
  event.preventDefault();
  if(event.key==='Escape'){selectedX=null;return}
  if(event.key==='Home'){selectedX=start;return}
  if(event.key==='End'){selectedX=end;return}
  const delta=['ArrowRight','ArrowUp'].includes(event.key)?1:-1;
  selectedX=Math.max(start,Math.min(end,cursor+delta));
 }
</script>

<div class="line-chart chart-bleed" bind:clientWidth={width} role="slider" tabindex="0"
 aria-label={title} aria-valuemin={start} aria-valuemax={end} aria-valuenow={cursor} aria-valuetext={info}
 onfocus={()=>selectedX??=start} onblur={()=>selectedX=null} onkeydown={keyPoint}
 onpointermove={observe} onpointerdown={observe} onpointercancel={()=>selectedX=null}
 onpointerleave={event=>{if(event.pointerType==='mouse')selectedX=null}}>
 <svg width="100%" {height} viewBox={'0 0 '+width+' '+height} aria-hidden="true">
  {#if base}
   <ChartWash path={path(base)} from={0} to={width} floor={bottom} color={base.color}/>
  {/if}
  {#if low<0&&high>=0}
   <line class="zero" x1="0" x2={width} y1={py(0)} y2={py(0)}/>
  {/if}
  {#each series as line}
   <path class="chart-stroke" d={path(line)} color={line.color} stroke="currentColor" stroke-dasharray={line.dashed?'6 5':undefined}/>
  {/each}
  {#if selectedX!==null}
   <line class="hairline" x1="0" x2={width} y1={cy} y2={cy}/>
   {#each selected as s}
    <circle cx={cx} cy={py(s.point.y)} r="10" fill={s.line.color} opacity=".13"/>
    <circle cx={cx} cy={py(s.point.y)} r="5" fill={s.line.color} stroke="var(--surface)" stroke-width="2"/>
   {/each}
  {/if}
  <text x="20" y={height-11}>{labels.find(t=>t.x===start)?.label??'Today'}</text>
  {#each labels.filter(t=>t.x!==start) as tick}
   <text text-anchor={tick.x===end?'end':'middle'} x={tick.x===end?width-20:px(tick.x)} y={height-11}>{tick.label}</text>
  {/each}
 </svg>
 <div class="line-readout chart-tip" aria-hidden="true" bind:offsetWidth={tipWidth} bind:offsetHeight={tipHeight} style:left={tip.left+'px'} style:top={tip.top+'px'}>
  {#if selectedX!==null}
   <span>{pointLabel(cursor)}</span>
   {#each selected as s}
    <div><span>{s.line.label}</span><b>{s.point.display}</b></div>
   {/each}
  {/if}
 </div>
</div>
<style>
 .line-chart{margin-block:12px 4px}
 text{fill:var(--muted);font:540 12px var(--font-body)}
 .zero{stroke:var(--critical);stroke-dasharray:4 4}
 .hairline{stroke:var(--chart-benchmark);stroke-dasharray:3 4;stroke-opacity:.6}
 .line-readout div{display:flex;align-items:baseline;justify-content:space-between;gap:12px;flex-wrap:wrap}
 .line-readout b{font-size:14px;font-weight:680}
</style>
