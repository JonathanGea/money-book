<script lang="ts">
 import Icon from './Icon.svelte';
 import {iconGroups,permitsIcon,type IconScope} from './icon-catalog';
 let {scope,value=$bindable(null),fallback,label='Icon'}:{scope:IconScope,value?:string|null,fallback:string,label?:string}=$props();
 let query=$state('');
 const order:Partial<Record<IconScope,string[]>>={
  account:['Money & assets'],asset:['Investment assets','Money & assets'],plan:['Travel & lifestyle']
 };
 const rank=(title:string,scope:IconScope)=>order[scope]?.indexOf(title)===-1?99:order[scope]?.indexOf(title)??0;
 let groups=$derived(iconGroups.map(group=>({
  title:group.title,icons:group.icons.filter(([key,label])=>permitsIcon(scope,key)&&
   (group.title+' '+label).toLowerCase().includes(query.trim().toLowerCase()))
 })).filter(group=>group.icons.length).sort((a,b)=>rank(a.title,scope)-rank(b.title,scope)));
 let current=$derived(value&&permitsIcon(scope,value)?value:fallback);
 let name=$derived(iconGroups.flatMap(group=>group.icons).find(([key])=>key===current)?.[1]??'Default');
</script>

<details class="icon-picker">
 <summary><span class="identity-icon"><Icon name={current} size={22}/></span><span><b>{label}</b><small>{name}{value?'':' · Default'}</small></span><Icon name="chevron" size={16}/></summary>
 <div class="icon-picker-content">
  <label>Search icons<input bind:value={query} type="search" placeholder="Try Coffee or Travel"/></label>
  <button type="button" class="quiet" disabled={!value} onclick={()=>value=null}>Use default</button>
  {#each groups as group}
   <fieldset><legend>{group.title}</legend><div>
    {#each group.icons as [key,title]}
     <button type="button" aria-label={title+' icon'} aria-pressed={value===key} title={title} onclick={()=>value=key}><Icon name={key} size={22}/><span>{title}</span></button>
    {/each}
   </div></fieldset>
  {:else}<p role="status">No matching icons</p>{/each}
 </div>
</details>
