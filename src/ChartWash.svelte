<script lang="ts">
 let {path,from,to,floor,color}:{path:string,from:number,to:number,floor:number,color:string}=$props();
 const id=$props.id();
</script>
<defs>
 <linearGradient id={id+'-wash'} x1="0" y1="0" x2="0" y2="1">
  <stop stop-color={color} stop-opacity=".2"/>
  <stop offset=".64" stop-color={color} stop-opacity=".065"/>
  <stop offset="1" stop-color={color} stop-opacity="0"/>
 </linearGradient>
</defs>
<path class="chart-wash" d={path+' L'+to+','+floor+' L'+from+','+floor+' Z'} fill={'url(#'+id+'-wash)'}/>
