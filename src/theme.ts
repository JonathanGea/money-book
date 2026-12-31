export type ThemeName = 'jade' | 'blueberry' | 'lagoon' | 'ink-mint';

interface Palette {
 brand: string;
 tint: string;
 accent: string;
 paper: string;
 deep: string;
 soft: string;
 spend: string;
}

export const palettes = {
 jade: {brand:'#006A4E',tint:'#C7E5D6',accent:'#A47B3B',paper:'#F6F8F6',deep:'#00553F',soft:'#EDF5F0',spend:'#426981'},
 blueberry: {brand:'#243D66',tint:'#A5B6D8',accent:'#F4C184',paper:'#F5F1E9',deep:'#192B49',soft:'#E7ECF6',spend:'#9A543C'},
 lagoon: {brand:'#12566B',tint:'#B9DCE0',accent:'#F2B398',paper:'#F6F4EA',deep:'#143B4A',soft:'#E5F1F1',spend:'#96514D'},
 'ink-mint': {brand:'#253E50',tint:'#C0E1C6',accent:'#E9CB77',paper:'#F7F5ED',deep:'#1C3241',soft:'#EAF1E7',spend:'#83633B'}
} satisfies Record<ThemeName,Palette>;

export const themeNames:Record<ThemeName,string>={jade:'Jade',blueberry:'Blueberry',lagoon:'Lagoon','ink-mint':'Ink Mint'};

export const semanticTokens = {
 'surface':'#FFFFFF','ink':'#182820','muted':'#56665E','line':'#E2E7E3','control-line':'#819189','white':'#FFFFFF',
 'success':'#116943','success-soft':'#EDF5F0','warning':'#9A4B13','warning-soft':'#FFF4E5',
 'critical':'#B42332','critical-soft':'#FDEEEF','info':'#305C79','info-soft':'#E6F0F7',
 'focus':'#1A5975','skin':'#EAA66F','skin-light':'#F5BA84','hair':'#222624','hair-lift':'#39403C',
 'art-shadow':'#112A25','art-white':'#FFF6DC','chart-benchmark':'#657B73',
 'font-body':'"DM Sans Variable", system-ui,sans-serif','font-display':'"Bricolage Grotesque Variable", system-ui,sans-serif',
 'space-1':'4px','space-2':'8px','space-3':'12px','space-4':'16px','space-5':'20px','space-6':'24px','space-8':'32px',
 'radius-sm':'8px','radius-md':'12px','radius-lg':'14px','radius-pill':'999px',
 'shadow-panel':'0 2px 4px #172e2310','shadow-modal':'0 24px 70px #172e2330',
 'motion-panel':'250ms','motion-press':'130ms','ease-out':'cubic-bezier(.2,.8,.2,1)','ease-drawer':'cubic-bezier(.32,.72,0,1)',
 'duration':'160ms','ease':'cubic-bezier(.2,.7,.3,1)','tap':'44px'
} as const;

const paletteNames:Record<keyof Palette,string>={brand:'brand',tint:'brand-tint',accent:'art-accent',paper:'paper',deep:'brand-deep',soft:'brand-soft',spend:'chart-spending'};

export function applyTheme(name:ThemeName){
 const root=document.documentElement;
 root.dataset.theme=name;
 for(const [token,value] of Object.entries(semanticTokens))root.style.setProperty('--'+token,value);
 for(const key of Object.keys(paletteNames) as (keyof Palette)[])root.style.setProperty('--'+paletteNames[key],palettes[name][key]);
 root.style.setProperty('--chart-income',palettes[name].brand);
 root.style.setProperty('--chart-actual',palettes[name].deep);
 root.style.setProperty('--chart-optional',palettes[name].spend);
}

export function readTheme():ThemeName{
 try{
  const saved=localStorage.getItem('moneybook.theme')??'';
  return Object.hasOwn(palettes,saved)?saved as ThemeName:'jade';
 }catch{return 'jade'}
}

export function selectTheme(name:ThemeName){
 applyTheme(name);
 try{localStorage.setItem('moneybook.theme',name)}catch{/* The selected theme still applies to this page. */}
}
