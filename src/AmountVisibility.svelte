<script lang="ts">
 import Icon from './Icon.svelte';
 let {hidden,toggle}:{hidden:boolean,toggle:()=>void}=$props();
 const label=$derived(hidden?'Show amounts':'Hide amounts');
</script>

<button type="button" class="visibility" aria-label={label} title={label} onclick={toggle}>
 <Icon name={hidden?'eye-off':'eye'} size={21}/>
</button>

<style>
 .visibility {
  display:inline-grid;place-items:center;flex:none;width:44px;height:44px;
  padding:0;border:0;border-radius:12px;background:transparent;color:var(--brand);cursor:pointer;
 }
 .visibility:hover {background:var(--surface-alt,var(--line))}
 .visibility:focus-visible {outline:2px solid var(--brand);outline-offset:1px}
</style>
