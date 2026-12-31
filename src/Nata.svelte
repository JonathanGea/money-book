<script lang="ts">
 let {mood='planning',compact=false}:{mood?:'planning'|'on-track'|'caution'|'saving'|'due',compact?:boolean}=$props();
 const token='nata-'+Math.random().toString(36).slice(2,10);
</script>
<svg class={compact?"compact":""} viewBox="0 0 260 186" fill="none" aria-hidden="true">
 <defs><filter id={token} color-interpolation-filters="sRGB" x="-5%" y="-5%" width="110%" height="110%">
  <feTurbulence type="fractalNoise" baseFrequency=".72" numOctaves="2" seed="8" result="seed"/>
  <feColorMatrix in="seed" type="saturate" values="0"/>
  <feComponentTransfer><feFuncA type="linear" slope=".16"/></feComponentTransfer>
  <feComposite in2="SourceAlpha" operator="in"/>
  <feBlend in="SourceGraphic" mode="multiply"/>
 </filter></defs>
 <g filter={'url(#'+token+')'}>
  <path d="M14 154C22 140 43 132 67 132c38 0 41 10 67 2 36-11 83-15 108 8 18 17-8 29-42 31l-120 3c-26-1-82-4-66-22Z" fill="var(--brand-tint)" opacity=".68"/>
  <path d="M214 147c-7-28-5-48 12-66m-11 53c-14-7-19-19-15-25m16 14c12-5 23-14 23-22m-19 10c-7-12-10-24-3-29" stroke="var(--brand)" stroke-width="2" stroke-linecap="round"/>
  <path d="M221 103c-6-14-6-24 1-31 4 12 4 21-1 31Zm-9 24c-14-3-21-12-19-20 11 3 17 9 19 20Zm5-6c9-13 16-18 25-16-3 9-11 15-25 16Z" fill="var(--brand)"/>
  <path d="M38 123c7-9 13-21 12-29m-5 18c-10-5-15-15-11-21 6 2 10 10 11 21Zm2 0c11-11 19-13 22-8-3 7-11 10-22 8Z" fill="var(--brand)" opacity=".65"/>
  <path d="M80 153c13-9 35-18 62-15 22 2 53 12 53 23-2 13-27 17-52 8l-23-7c-23 13-52 14-55 4-1-4 6-11 15-13Z" fill="var(--brand-deep)"/>
  <path d="M111 148c4-9 13-19 29-23 22-5 41 3 51 15 10 13-2 23-16 24-14 1-23-6-35-10-9 4-23 10-37 13-16 4-30 1-32-7-3-9 17-18 28-21" fill="var(--brand)"/>
  <path d="M164 162c11 1 20 4 24 10 3 4-1 8-9 8-14 0-23-5-31-10 6 0 11-3 16-8Zm-59 1c-16-4-24 0-30 6-4 4-1 9 5 9 14 1 23-3 32-8l-7-7Z" fill="var(--art-white)" stroke="var(--brand-deep)" stroke-width="2"/>
  <path d="m83 169 3 5m3-7 4 6m78-5 3 7m4-4 2 5" stroke="var(--brand-deep)" stroke-width="1.5" opacity=".7"/>
  <path d="M126 92c-25 3-47 20-48 45 0 10 16 14 34 10l53-6 20-15c-8-27-33-38-59-34Z" fill="var(--art-white)"/>
  <path d="M128 89c-10 2-24 8-28 16l9 39 58 2 14-16-17-32-19-10Z" fill="var(--brand)"/>
  <path d="m123 84-3 18c5 7 20 11 27 1l-2-21Z" fill="var(--skin)"/>
  <path d="M100 67c-3-15 3-35 17-43 17-11 41-7 50 12 7 15 8 33 2 46-6 13-22 20-37 17-18-4-29-16-32-32Z" fill="var(--skin-light)"/>
  <path d="M107 78c-9 5-15-1-15-9 0-5 6-9 11-6l4 15Zm65-22c8-4 12 1 11 7-1 5-4 9-10 10Z" fill="var(--skin)"/>
  <path d="M96 67c-10-4-18-15-14-23 2 4 6 6 10 5-9-8-10-16-6-23 4 7 11 8 19 2-3-8 2-16 8-20-1 10 7 10 13 4 10-9 24-9 34-3 7 4 11 10 12 16 6-3 10-6 11-11 7 16-2 27-12 29l-9-9c-6 9-19 12-35 8-6 12-17 15-24 15l-1 11Z" fill="var(--hair)"/>
  <path d="M94 41c11 0 18-7 21-15m4 4c8 2 15-1 21-9 8-9 15-10 24-5m-29 23c11 1 20-3 24-9" stroke="var(--hair-lift)" stroke-width="3" stroke-linecap="round"/>
  {#if mood==='caution'||mood==='due'}
   <path d="M119 58c4-4 8-4 11-1m17-1c3-2 7-1 10 3m-22 22c3-4 8-4 11 0" stroke="var(--hair)" stroke-width="2.2" stroke-linecap="round"/>
  {:else}
   <path d="M118 56c4-4 8-4 11-3m18-1c3-1 7 0 9 3" stroke="var(--hair)" stroke-width="2.5" stroke-linecap="round"/>
   <path d="M132 77c6 1 11 0 16-3-1 9-12 13-16 3Z" fill="var(--hair)"/>
   <path d="M135 78c4 0 7-1 11-2l-2 4c-3 1-6 0-9-2Z" fill="var(--art-white)"/>
  {/if}
  <ellipse cx="126" cy="64" rx="3.2" ry="4.4" fill="var(--hair)"/><ellipse cx="153" cy="63" rx="3.1" ry="4.3" fill="var(--hair)"/>
  <path d="M140 64c5 5 5 10 0 10" stroke="var(--skin)" stroke-width="2" stroke-linecap="round"/>
  <path d="M89 125c7-7 20-14 34-11l11 8-34 21c-10 1-20-6-11-18Z" fill="var(--art-white)"/>
  <path d="M117 120c1-6 10-11 16-10 5 1 8 6 6 10-3 7-16 13-20 8-2-2-3-4-2-8Z" fill="var(--skin-light)"/>
  <path d="M179 119c-10-5-18 0-21 9-3 7 7 11 15 8 10-3 12-11 6-17Z" fill="var(--skin)"/>
  <path d="m119 118 11-19" stroke="var(--hair)" stroke-width="3" stroke-linecap="round"/>
  <path d="M128 114c13 0 20 5 27 10 10-11 23-14 34-14l-8 37c-11 1-21 5-28 13-8-6-15-9-28-10z" fill="var(--art-white)" stroke="var(--brand-deep)" stroke-width="2"/>
  <path d="M128 118c11 0 21 5 27 10l-2 34c-8-5-18-8-30-9z" fill="var(--brand-deep)"/>
  <path d="M155 128c10-9 24-14 35-13l-8 34c-12 2-22 6-29 13z" fill="var(--brand)" stroke="var(--brand-deep)" stroke-width="1.5"/>
  <path d="M162 135c5-3 9-4 15-6m-16 12c3-2 7-4 12-4" stroke="var(--art-accent)" stroke-width="1.8" stroke-linecap="round"/>
  <path d="M199 60c12-5 23 2 20 15-2 6-7 9-13 9l-9 5 2-8c-9-5-8-17 0-21Z" fill="var(--art-accent)"/>
  {#if mood==='caution'||mood==='due'}
   <path d="M205 65v8m0 4v1" stroke="var(--ink)" stroke-width="2.2" stroke-linecap="round"/>
  {:else if mood==='saving'}
   <path d="M205 76v-11m-4 4 4-4 5 4" stroke="var(--ink)" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>
  {:else}
   <path d="m200 72 3 3 6-7" stroke="var(--ink)" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>
  {/if}
 </g>
</svg>
<style>
 svg{display:block;width:100%;height:auto;overflow:visible}
 .compact{max-width:145px}
</style>
