export type IconScope='category'|'account'|'plan'|'asset';

export const iconGroups:ReadonlyArray<{title:string,icons:ReadonlyArray<readonly [string,string]>}>=[
 {title:'Food & drink',icons:[['coffee','Coffee'],['meal','Meals'],['cart','Groceries']]},
 {title:'Home & bills',icons:[['home','Housing'],['utility','Utilities'],['receipt','Bills'],['shield','Insurance']]},
 {title:'Travel & lifestyle',icons:[['transport','Transport'],['airplane','Travel'],['health','Health'],['gift','Gifts'],['shopping','Shopping'],['heart','Giving'],['book','Learning'],['calendar','Occasion'],['star','Goal']]},
 {title:'Money & assets',icons:[['bank','Bank'],['wallet','Wallet'],['cash','Cash'],['card','Credit card'],['portfolio','Portfolio'],['circle','Savings Circle'],['briefcase','Work'],['category','General']]},
 {title:'Investment assets',icons:[['stock','Stocks'],['bond','Bonds'],['fund','Funds'],['property','Property']]}
] as const;

const allowed={
 category:new Set(iconGroups.filter(group=>group.title!=='Investment assets').flatMap(group=>group.icons.map(([key])=>key))),
 account:new Set(['bank','wallet','cash','card','portfolio','circle','home','shield','star']),
 asset:new Set(['portfolio','stock','bond','fund','property','bank','wallet','cash','card','circle','home','shield','star']),
 plan:new Set(['airplane','calendar','gift','star','home','health','transport','meal','heart','book','receipt'])
};
const all=new Set<string>(iconGroups.flatMap(group=>group.icons.map(([key])=>key)));
export const permitsIcon=(scope:IconScope,key:string)=>all.has(key)&&allowed[scope].has(key);

export function categoryIcon(category?:{name?:string,icon_key?:string,parent?:string},parent?:{name?:string,icon_key?:string}){
 if(category?.icon_key&&permitsIcon('category',category.icon_key))return category.icon_key;
 const name=category?.name??'';
 if(/coffee|kopi/i.test(name))return 'coffee';
 // Automatic glyphs are display-only. Persisted picker keys use the database allowlist.
 if(/family|keluarga/i.test(name))return 'family';
 if(/fashion|clothing|pakaian/i.test(name))return 'shirt';
 if(/party|pesta/i.test(name))return 'party';
 if(/^(beverages?|drinks?|minuman)$/i.test(name.trim()))return 'glass';
 if(/bank interest|bunga bank/i.test(name))return 'bank';
 if(/electricity|utilities/i.test(name))return 'utility';
 if(/education|learning/i.test(name))return 'book';
 if(/salary|bonus|payroll/i.test(name))return 'briefcase';
 if(/income|earnings/i.test(name))return 'cash';
 if(/lifestyle|personal care/i.test(name))return 'heart';
 if(/shopping/i.test(name))return 'shopping';
 if(/meals|food|beverage|restaurant|makan|snacks/i.test(name))return 'meal';
 if(/grocer|supermarket/i.test(name))return 'cart';
 if(/travel|trip|holiday/i.test(name))return 'airplane';
 if(/house|housing|rent|home/i.test(name))return 'home';
 if(/transport|commut/i.test(name))return 'transport';
 if(/health|medic/i.test(name))return 'health';
 if(/gift|social/i.test(name))return 'gift';
 if(/bills|fixed/i.test(name))return 'receipt';
 return parent?categoryIcon(parent):'category';
}

export function accountIcon(account?:{kind?:string,icon_key?:string}){
 if(account?.icon_key&&permitsIcon(account.kind==='investment'?'asset':'account',account.icon_key))return account.icon_key;
 return ({bank:'bank',cash:'cash',wallet:'wallet',credit:'card',investment:'portfolio',arisan:'circle',receivable:'receivables'} as Record<string,string>)[account?.kind??'']??'accounts';
}

export function planIcon(plan?:{kind?:string,icon_key?:string}){
 return plan?.icon_key&&permitsIcon('plan',plan.icon_key)?plan.icon_key:plan?.kind==='event'?'calendar':'star';
}
