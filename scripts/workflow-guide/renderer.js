// The guide's renderer, spliced into the guide by generate_workflow_guide.py: edit it
// here, not in a generated guide. Plain React.createElement, so no compiler is shipped.
const{useState,useEffect}=React;
const h=React.createElement;
const LANGS=["fr","en"];
const LANG_KEY="workflow-guide-lang";
function initialLang(){
  try{const s=localStorage.getItem(LANG_KEY);if(LANGS.indexOf(s)>=0)return s}catch(e){}
  return((navigator.language||"en").toLowerCase().indexOf("fr")===0)?"fr":"en";
}
const TC={"\/code-review":"#3B82F6","\/sync-setup":"#3B82F6","\/new-app":"#3B82F6","\/audit":"#3B82F6","\/cleanup":"#3B82F6","\/plan":"#3B82F6","\/context":"#3B82F6","\/rename":"#3B82F6","superpowers":"#A855F7","hook":"#F59E0B","conversation":"#64748B","manuel":"#64748B","claude":"#8B5CF6","npm":"#EF4444","git":"#F97316","gh ":"#F97316","skill":"#10B981","rapport":"#10B981","automatique":"#10B981","review":"#A855F7","prompt":"#8B5CF6","\u00e9dition":"#64748B","owner":"#64748B"};
function gtc(t){const l=t.toLowerCase();for(const[k,c]of Object.entries(TC)){if(l.includes(k))return c}return"#94A3B8"}
const F="'JetBrains Mono','SF Mono','Fira Code','Cascadia Code',monospace";
const pill=(bg,color,text,key)=>h("span",{key,style:{fontSize:10,padding:"2px 7px",borderRadius:4,background:bg,color,fontWeight:600}},text);
// Header counts: drop the plural "s" at 1. Works for both languages here
// (commands/commandes, scenarios/scénarios, agents, skills, hooks).
const pl=(n,word)=>`${n} ${n===1&&word.endsWith("s")?word.slice(0,-1):word}`;

// Shared styles of the reference cards (commands, agents, skills, hooks, mods).
const card={padding:"14px 18px",borderRadius:8,background:"#0F172A",border:"1px solid #1E293B"};
const cardHead={display:"flex",alignItems:"center",gap:8,marginBottom:6,flexWrap:"wrap"};
const cardName={fontSize:14,fontWeight:800,color:"#F8FAFC"};
const cardDesc={fontSize:11,color:"#94A3B8",lineHeight:1.5};
const column={display:"flex",flexDirection:"column",gap:8};
const note={padding:"12px 16px",borderRadius:8,background:"#1E293B",marginTop:8};
const noteText={fontSize:11,color:"#64748B",lineHeight:1.6};

function commandsTab(U,t){
  return h("div",{style:{display:"flex",flexDirection:"column",gap:12}},
    COMMANDS.map((c,i)=>h("div",{key:i,style:{padding:"16px 20px",borderRadius:10,background:"#0F172A",border:"1px solid #1E293B"}},
      h("div",{style:{display:"flex",alignItems:"center",gap:10,marginBottom:8,flexWrap:"wrap"}},
        h("code",{style:{fontSize:16,fontWeight:800,color:"#3B82F6"}},c.name),
        t(c,"args")&&h("code",{style:{fontSize:12,color:"#64748B"}},t(c,"args")),
        pill("#8B5CF622","#8B5CF6","model: "+c.model),
        c.effort&&pill("#3B82F622","#3B82F6","effort: "+c.effort)),
      h("p",{style:{fontSize:12,color:"#CBD5E1",lineHeight:1.6,marginBottom:10}},t(c,"desc")),
      h("div",{style:{display:"flex",gap:16,flexWrap:"wrap",fontSize:11}},
        h("div",null,
          h("span",{style:{color:"#64748B"}},U.agentsLabel),
          t(c,"agents").length
            ?t(c,"agents").map((a,j)=>h("span",{key:j},j>0&&", ",h("span",{style:{color:"#8B5CF6"}},a)))
            :h("span",{style:{color:"#475569"}},U.noneLabel)),
        h("div",null,
          h("span",{style:{color:"#64748B"}},U.whenLabel),
          h("span",{style:{color:"#94A3B8"}},t(c,"when")))))));
}

function agentsTab(U,t){
  return h("div",{style:{display:"flex",flexDirection:"column",gap:24}},
    h("div",null,
      h("h3",{style:{fontSize:14,fontWeight:700,color:"#8B5CF6",marginBottom:12}},U.agentsHeading),
      h("div",{style:column},
        AGENTS.map((a,i)=>h("div",{key:i,style:card},
          h("div",{style:cardHead},
            h("code",{style:cardName},a.name),
            pill("#8B5CF622","#8B5CF6",a.model),
            a.effort&&pill("#3B82F622","#3B82F6","effort: "+a.effort),
            a.memory&&pill("#EF444422","#EF4444","memory: project"),
            a.skills.map(s=>pill("#10B98122","#10B981","skill: "+s,s))),
          h("p",{style:cardDesc},t(a,"desc")))))),
    h("div",null,
      h("h3",{style:{fontSize:14,fontWeight:700,color:"#10B981",marginBottom:12}},U.skillsHeading),
      h("div",{style:column},
        SKILLS.map((s,i)=>h("div",{key:i,style:card},
          h("div",{style:cardHead},
            h("code",{style:cardName},s.name),
            pill("#10B98122","#10B981","agent skill")),
          h("p",{style:{...cardDesc,marginBottom:4}},t(s,"desc")),
          h("div",{style:{fontSize:10,color:"#475569"}},U.preloadedIn,s.preloaded.map(p=>h("span",{key:p,style:{color:"#8B5CF6"}},p," "))),
          h("div",{style:{fontSize:10,color:"#475569"}},s.file))))));
}

function hooksTab(U,t){
  return h("div",{style:column},
    HOOKS.map((k,i)=>h("div",{key:i,style:card},
      h("div",{style:cardHead},
        h("code",{style:cardName},k.name),
        pill("#F59E0B22","#F59E0B",k.event),
        pill("#10B98122","#10B981",k.mode)),
      h("p",{style:cardDesc},t(k,"desc")))),
    h("div",{style:note},
      h("p",{style:noteText},
        U.hooksNoteA,h("strong",{style:{color:"#10B981"}},U.hooksNoteAdvisory),U.hooksNoteB,h("strong",null,U.hooksNoteBlocking),U.hooksNoteC,h("code",null,U.hooksNoteCode),U.hooksNoteD)));
}

function modsTab(U,t){
  return h("div",{style:column},
    MODS.map((m,i)=>h("div",{key:i,style:card},
      h("div",{style:cardHead},
        h("code",{style:cardName},m.name),
        m.commands.length?m.commands.map(c=>h("span",{key:c},pill("#3B82F622","#3B82F6",c))):pill("#64748B22","#64748B",U.modsNoCommand),
        m.loaded?pill("#10B98122","#10B981",U.modsLoaded):pill("#EF444422","#EF4444",U.modsNotLoaded)),
      h("p",{style:cardDesc},t(m,"desc")))),
    h("div",{style:note},
      h("p",{style:noteText},U.modsNoteA,h("code",null,U.modsNoteCode),U.modsNoteB)));
}

function scenarioDetail(U,t,ac){
  const cat=CATEGORIES[ac.category];
  return h("div",{style:{display:"flex",flexDirection:"column",gap:14}},
    h("div",{style:{padding:"14px 18px",borderRadius:10,background:cat.bg,border:"1px solid "+cat.color+"33"}},
      h("div",{style:{display:"flex",alignItems:"center",gap:10,marginBottom:4}},
        h("span",{style:{fontSize:22}},ac.icon),
        h("h2",{style:{fontSize:17,fontWeight:700,color:"#F8FAFC",margin:0}},t(ac,"title"))),
      h("p",{style:{fontSize:12,color:"#94A3B8",margin:0}},t(ac,"when"))),
    h("div",{style:{display:"flex",flexDirection:"column",gap:2}},
      // Colour is keyed off the canonical (fr) tool label so both languages render identically.
      ac.steps.map((st,i)=>{const tc=gtc(st.tool);return h("div",{key:i,style:{display:"grid",gridTemplateColumns:"26px 1fr",gap:10}},
        h("div",{style:{display:"flex",flexDirection:"column",alignItems:"center"}},
          h("div",{style:{width:26,height:26,borderRadius:"50%",display:"flex",alignItems:"center",justifyContent:"center",background:"#1E293B",border:"2px solid "+tc,fontSize:10,fontWeight:800,color:tc}},i+1),
          i<ac.steps.length-1&&h("div",{style:{width:2,flex:1,background:"#1E293B",minHeight:6}})),
        h("div",{style:{padding:"8px 12px",marginBottom:3,borderRadius:7,background:"#0F172A",border:"1px solid #1E293B"}},
          h("div",{style:{display:"flex",alignItems:"center",gap:7,flexWrap:"wrap",marginBottom:3}},
            h("span",{style:{fontSize:12,fontWeight:700,color:"#F8FAFC"}},t(st,"action")),
            h("code",{style:{fontSize:10,padding:"2px 7px",borderRadius:4,background:tc+"18",color:tc,fontWeight:600}},t(st,"tool"))),
          h("p",{style:{fontSize:11,color:"#64748B",margin:0,lineHeight:1.4}},t(st,"detail")),
          h("div",{style:{fontSize:10,color:"#475569",marginTop:3}},t(st,"where"))))})),
    h("div",{style:{padding:"12px 16px",borderRadius:8,background:"#EF444410",border:"1px solid #EF444433"}},
      h("div",{style:{fontSize:11,fontWeight:700,color:"#EF4444",marginBottom:6}},U.trapsTitle),
      t(ac,"traps").map((tr,i)=>h("div",{key:i,style:{fontSize:11,color:"#FCA5A5",lineHeight:1.5,paddingLeft:12,position:"relative",marginBottom:2}},
        h("span",{style:{position:"absolute",left:0}},"•"),tr))),
    h("div",{style:{display:"flex",gap:10,flexWrap:"wrap",padding:"8px 12px",borderRadius:6,background:"#0F172A",border:"1px solid #1E293B"}},
      [{l:"/command",c:"#3B82F6"},{l:"plugin",c:"#A855F7"},{l:"hook",c:"#F59E0B"},{l:"terminal",c:"#F97316"},{l:U.legendProject,c:"#64748B"},{l:"auto",c:"#10B981"}].map(x=>
        h("div",{key:x.l,style:{display:"flex",alignItems:"center",gap:4}},
          h("div",{style:{width:7,height:7,borderRadius:"50%",background:x.c}}),
          h("span",{style:{fontSize:9,color:"#64748B"}},x.l)))));
}

function App(){
  const[aid,setAid]=useState(null);const[flt,setFlt]=useState("all");const[tab,setTab]=useState("scenarios");
  const[lang,setLang]=useState(initialLang);
  useEffect(()=>{
    document.documentElement.lang=lang;
    document.title=UI[lang].title;
    try{localStorage.setItem(LANG_KEY,lang)}catch(e){}
  },[lang]);
  // Stacked on a phone, the detail opens below the whole list: bring it into view.
  useEffect(()=>{
    if(aid&&window.matchMedia("(max-width:640px)").matches)document.querySelector(".sc-detail").scrollIntoView({block:"start"});
  },[aid]);
  const U=UI[lang];
  // Resolve a prose field for the active language, falling back to French.
  const t=(o,k)=>(lang==="en"&&o[k+"_en"]!=null&&o[k+"_en"]!=="")?o[k+"_en"]:o[k];
  const fl=flt==="all"?SCENARIOS:SCENARIOS.filter(s=>s.category===flt);const ac=SCENARIOS.find(s=>s.id===aid);
  const tabs=[{id:"scenarios",label:U.tabScenarios},{id:"commands",label:U.tabCommands},{id:"agents",label:U.tabAgents},{id:"hooks",label:U.tabHooks},{id:"mods",label:U.tabMods}];
  const filters=[{id:"all",label:U.filterAll,color:"#94A3B8"},...Object.entries(CATEGORIES).map(([id,c])=>({id,label:t(c,"label"),color:c.color}))];
  return h("div",{style:{fontFamily:F,background:"#0A0E1A",color:"#E2E8F0",minHeight:"100vh",padding:20}},
    h("div",{style:{maxWidth:980,margin:"0 auto"}},
      h("div",{style:{marginBottom:20,display:"flex",alignItems:"flex-start",justifyContent:"space-between",gap:16,flexWrap:"wrap"}},
        h("div",null,
          h("h1",{style:{fontSize:20,fontWeight:700,color:"#F8FAFC",margin:0}},U.title),
          h("p",{style:{fontSize:12,color:"#64748B",margin:"4px 0 0"}},pl(SCENARIOS.length,U.scenarios)," · ",pl(COMMANDS.length,U.commands)," · ",pl(AGENTS.length,U.agents)," · ",pl(SKILLS.length,U.skills)," · ",pl(HOOKS.length,U.hooks)," · ",pl(MODS.length,U.mods))),
        h("div",{style:{display:"flex",borderRadius:6,overflow:"hidden",border:"1px solid #1E293B"}},
          LANGS.map(l=>h("button",{key:l,onClick:()=>setLang(l),"aria-pressed":lang===l,style:{padding:"6px 12px",fontSize:11,fontWeight:700,fontFamily:F,background:lang===l?"#1E293B":"transparent",color:lang===l?"#F8FAFC":"#64748B",border:"none",transition:"all 0.15s"}},l.toUpperCase())))),

      // Tabs
      h("div",{style:{display:"flex",flexWrap:"wrap",gap:2,marginBottom:20,borderBottom:"1px solid #1E293B"}},
        tabs.map(tb=>h("button",{key:tb.id,onClick:()=>{setTab(tb.id);setAid(null);setFlt("all")},style:{padding:"10px 18px",fontSize:12,fontWeight:600,fontFamily:F,background:tab===tb.id?"#1E293B":"transparent",color:tab===tb.id?"#F8FAFC":"#64748B",border:"none",borderBottom:tab===tb.id?"2px solid #3B82F6":"2px solid transparent",transition:"all 0.15s"}},tb.label))),

      tab==="commands"&&commandsTab(U,t),
      tab==="agents"&&agentsTab(U,t),
      tab==="hooks"&&hooksTab(U,t),
      tab==="mods"&&modsTab(U,t),

      tab==="scenarios"&&h(React.Fragment,null,
        h("div",{style:{display:"flex",gap:6,marginBottom:16,flexWrap:"wrap"}},
          filters.map(f=>h("button",{key:f.id,onClick:()=>{setFlt(f.id);setAid(null)},style:{padding:"6px 14px",fontSize:11,fontWeight:600,fontFamily:F,borderRadius:6,background:flt===f.id?f.color+"22":"#1E293B",color:flt===f.id?f.color:"#64748B",border:"1px solid "+(flt===f.id?f.color+"44":"#334155"),transition:"all 0.15s"}},f.label))),
        h("div",{className:"sc-row",style:{display:"flex",gap:16,minHeight:"65vh"}},
          h("div",{className:"sc-list",style:{width:260,flexShrink:0,display:"flex",flexDirection:"column",gap:6}},
            fl.map(s=>{const ct=CATEGORIES[s.category];const on=aid===s.id;return h("button",{key:s.id,onClick:()=>setAid(on?null:s.id),style:{display:"flex",alignItems:"center",gap:10,padding:"10px 14px",borderRadius:8,border:"1px solid "+(on?ct.color+"66":"#1E293B"),background:on?ct.bg:"#0F172A",textAlign:"left",fontFamily:F,transition:"all 0.15s"}},
              // A button does not inherit the page's text colour: without one here the glyph is black.
              h("span",{style:{fontSize:18,lineHeight:1,color:"#E2E8F0",opacity:on?1:0.5}},s.icon),
              h("div",{style:{flex:1}},
                h("div",{style:{fontSize:12,fontWeight:700,color:on?"#F8FAFC":"#94A3B8"}},t(s,"title")),
                h("div",{style:{fontSize:10,color:"#64748B",marginTop:2}},t(s,"frequency"))),
              h("span",{style:{fontSize:9,padding:"2px 6px",borderRadius:3,background:ct.color+"22",color:ct.color,fontWeight:600}},t(ct,"label").slice(0,3).toUpperCase()))})),
          h("div",{className:"sc-detail",style:{flex:1,minWidth:0}},
            !ac
              ?h("div",{className:"sc-empty",style:{height:"100%",display:"flex",alignItems:"center",justifyContent:"center",borderRadius:10,border:"1px dashed #1E293B",color:"#334155",fontSize:13}},U.emptyState)
              :scenarioDetail(U,t,ac))))));
}
ReactDOM.render(h(App),document.getElementById("root"));
