<script lang="ts">
 import {fade} from 'svelte/transition';
 import {cubicOut} from 'svelte/easing';

 let {pose,eager=false}:{pose:'ledger'|'worry'|'celebrate'|'calendar'|'split'|'empty',eager?:boolean}=$props();
 function poseMotion(node:HTMLElement){
  const reduced=matchMedia('(prefers-reduced-motion: reduce)').matches;
  return fade(node,{duration:reduced?0:180,easing:cubicOut});
 }
</script>

<div class="pocket-art" aria-hidden="true">
 {#key pose}
  <div class="pose" transition:poseMotion>
   <img src={'/nata/'+pose+'.webp'} alt="" decoding="async" loading={eager?'eager':'lazy'} class={{celebrate:pose==='celebrate'}}/>
  </div>
 {/key}
</div>

<style>
 .pocket-art{display:grid;place-items:center;min-width:0}
 .pose{grid-area:1/1;min-width:0;width:100%}
 img{display:block;width:100%;height:100%;max-height:var(--nata-height,155px);object-fit:contain;animation:pose-in var(--motion-panel,220ms) var(--ease-out,ease-out) both}
 img.celebrate{animation-name:celebrate}
 @keyframes pose-in{from{transform:translateY(5px) rotate(-1.5deg)}to{transform:none}}
 @keyframes celebrate{from{transform:translateY(5px) rotate(2deg)}to{transform:none}}
 @media(prefers-reduced-motion:reduce){img,img.celebrate{animation:none}}
</style>
