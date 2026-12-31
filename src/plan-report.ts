export function planReport(api:any,data:any,version=0){
 const today=data.today;
 const year=+today.slice(0,4);
 const limit=String(year+5)+(today.endsWith('02-29')?'-02-28':today.slice(4));
 const latest=data.wealth.goals.filter(g=>!g.archived&&g.due>today).map(g=>g.due).sort().at(-1);
 const through=[limit,latest??String(year+1)+'-12-31'].sort()[0];
 return api('goals/plan?through='+through+'&v='+version);
}
