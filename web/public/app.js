"use strict";
/* iOS 应用壳：注入类名，让顶部让出状态栏区域（浏览器打开时无 __nativeInfo，不生效） */
try{ if (window.__nativeInfo && window.__nativeInfo.platform === "ios-app") document.documentElement.classList.add("ios-shell"); }catch(e){}
/* ==========================================================================
   智阅题库 · 自动批改刷题系统  (单文件 / 纯前端 / localStorage)
   分层：0 工具 → 1 存储 → 2 解析导入 → 3 批改引擎 → 4 视图 → 5 考试引擎
   ========================================================================== */

/* ========== 0. 工具函数 ========== */
const LS = (typeof localStorage !== "undefined") ? localStorage : null;
const MEMFALLBACK = {};
const store = {
  get(k){ try{ return LS ? LS.getItem(k) : (MEMFALLBACK[k] ?? null) }catch(e){ return MEMFALLBACK[k] ?? null } },
  set(k,v){ try{ if(LS) LS.setItem(k,v); else MEMFALLBACK[k]=v; return true }catch(e){ MEMFALLBACK[k]=v; return false } },
  del(k){ try{ if(LS) LS.removeItem(k); else delete MEMFALLBACK[k] }catch(e){ delete MEMFALLBACK[k] } }
};
const KEY = { db:"zhiyue_quiz_db_v1", draft:"zhiyue_quiz_draft_v1", vault:"zhiyue_vault_v1" };

const uid = (p="id") => p + "_" + Date.now().toString(36) + Math.random().toString(36).slice(2,7);
const now = () => Date.now();
const clamp = (n,a,b) => Math.min(b,Math.max(a,n));
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const clone = (o) => JSON.parse(JSON.stringify(o));
const LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
const sum = (a) => a.reduce((x,y)=>x+y,0);
const uniq = (a) => Array.from(new Set(a));
const round1 = (n) => Math.round(n*10)/10;
const round05 = (n) => Math.round(n*2)/2;
const pct = (a,b) => b>0 ? Math.round(a/b*100) : 0;

function shuffle(arr){
  const a = arr.slice();
  for(let i=a.length-1;i>0;i--){ const j = Math.floor(Math.random()*(i+1)); [a[i],a[j]]=[a[j],a[i]] }
  return a;
}
function pad2(n){ return String(n).padStart(2,"0") }
function fmtDur(sec){
  sec = Math.max(0, Math.floor(sec));
  const h = Math.floor(sec/3600), m = Math.floor((sec%3600)/60), s = sec%60;
  return h>0 ? h+":"+pad2(m)+":"+pad2(s) : pad2(m)+":"+pad2(s);
}
function fmtDurCn(sec){
  sec = Math.max(0, Math.floor(sec));
  const h = Math.floor(sec/3600), m = Math.floor((sec%3600)/60), s = sec%60;
  if(h>0) return h+" 小时 "+m+" 分";
  if(m>0) return m+" 分 "+s+" 秒";
  return s+" 秒";
}
function fmtDate(ts){
  const d = new Date(ts);
  return d.getFullYear()+"-"+pad2(d.getMonth()+1)+"-"+pad2(d.getDate())+" "+pad2(d.getHours())+":"+pad2(d.getMinutes());
}
function fmtDateShort(ts){
  const d = new Date(ts), t = new Date();
  const same = d.toDateString() === t.toDateString();
  return same ? ("今天 "+pad2(d.getHours())+":"+pad2(d.getMinutes())) : (pad2(d.getMonth()+1)+"-"+pad2(d.getDate())+" "+pad2(d.getHours())+":"+pad2(d.getMinutes()));
}
function getPath(o,path){ return path.split(".").reduce((a,k)=> (a==null?a:a[k]), o) }
function setPath(o,path,v){
  const ks = path.split("."); const last = ks.pop();
  let t = o; for(const k of ks){ if(typeof t[k] !== "object" || t[k]===null) t[k]={}; t=t[k] }
  t[last] = v; return o;
}
function download(name, content, mime){
  const blob = content instanceof Blob ? content : new Blob([content], {type:(mime||"text/plain")+";charset=utf-8"});
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url; a.download = name; document.body.appendChild(a); a.click();
  setTimeout(()=>{ URL.revokeObjectURL(url); a.remove() }, 400);
}
/* 富文本白名单渲染：允许常见排版标签，其余转义 */
const ALLOWED_TAGS = ["br","b","strong","i","em","u","s","sub","sup","small","span","p","div","img","code","pre","hr","ul","ol","li","table","thead","tbody","tr","td","th","math","mi","mn","mo","msup","msub","mfrac","msqrt","mrow","annotation","semantics","mtext"];
function rich(text){
  let s = String(text ?? "");
  /* 超长富文本直接截断，防止恶意题库用大体积内容拖垮渲染 */
  if(s.length > 200000) s = s.slice(0, 200000);
  if(!/<[a-z][\s\S]*>/i.test(s)) return esc(s).replace(/\n/g,"<br>");
  const tmp = document.createElement("div");
  tmp.innerHTML = s;
  let imgCount = 0;
  (function walk(node){
    const kids = Array.from(node.childNodes);
    for(const el of kids){
      if(el.nodeType === 3) continue;
      if(el.nodeType !== 1){ el.remove(); continue }
      const tag = el.tagName.toLowerCase();
      if(!ALLOWED_TAGS.includes(tag)){
        if(tag === "script" || tag === "style" || tag === "iframe" || tag === "object" || tag === "embed" || tag === "link" || tag === "meta"){ el.remove(); continue }
        const frag = document.createDocumentFragment();
        while(el.firstChild) frag.appendChild(el.firstChild);
        el.replaceWith(frag);
        continue;
      }
      /* 图片只收有限类型的内联 base64（≤400KB、全篇 ≤8 张）：
         外链图片会向第三方服务器暴露访问者 IP，一律降级为 alt 文本 */
      if(tag === "img"){
        let src = el.getAttribute("src") || "";
        const isAsset = /^asset:\/\//.test(src);
        if(isAsset){
          const id = src.slice(8);
          const d = (typeof ASSET_MEM !== "undefined" && ASSET_MEM[id]) ? ASSET_MEM[id] : "";
          if(d) src = d;
          el.setAttribute("src", src);
        }
        const okData = /^data:image\/(png|jpe?g|gif|webp);base64,/i.test(src) && (isAsset ? src.length <= 2500000 : src.length <= 400000);
        if(!okData || imgCount >= (isAsset ? 16 : 8)){
          el.replaceWith(document.createTextNode(el.getAttribute("alt") || "[图片]"));
          continue;
        }
        imgCount++;
      }
      for(const at of Array.from(el.attributes)){
        const n = at.name.toLowerCase();
        if(n.startsWith("on")) el.removeAttribute(at.name);
        else if(n === "href" || n === "src" || n === "xlink:href"){
          if(/^\s*(javascript|data|vbscript):/i.test(at.value) && !(tag==="img" && /^\s*data:image\/(png|jpe?g|gif|webp);base64,/i.test(at.value))) el.removeAttribute(at.name);
        } else if(n === "width" || n === "height"){
          /* 尺寸只收纯数字/百分比且不超过 1200，防止超大值撑爆布局 */
          if(!/^\d{1,4}%?$/.test(at.value) || parseInt(at.value, 10) > 1200) el.removeAttribute(at.name);
        } else if(!["class","alt","title","colspan","rowspan","src","href","target","rel"].includes(n)){
          /* style / id 等一律删除：任意 CSS 可干扰整页布局甚至覆盖点击区域 */
          el.removeAttribute(at.name);
        }
      }
      if(tag === "a" && el.getAttribute("target")) el.setAttribute("rel", "noopener noreferrer");
      walk(el);
    }
  })(tmp);
  return tmp.innerHTML;
}
/* 富文本降级为纯文本预览：先剥标签再转义再截断，避免列表里出现 &lt;b&gt; 原始标记 */
function plain(text, n){
  const s = String(text ?? "").replace(/<[^>]*>/g, " ").replace(/&nbsp;/gi, " ").replace(/\s+/g, " ").trim();
  const cut = n && s.length > n ? s.slice(0, n) : s;
  return esc(cut) + (n && s.length > n ? "…" : "");
}
const TYPE_NAMES = { single:"单选题", multi:"多选题", judge:"判断题", fill:"填空题", short_answer:"简答题" };
const TYPE_ORDER = ["single","multi","judge","fill","short_answer"];
const typeName = (t) => TYPE_NAMES[t] || "题目";
const typeIcon = (t) => ({single:"①",multi:"☑",judge:"✓",fill:"＿",short_answer:"✎"}[t] || "•");

/* ========== 1. 存储层 ========== */
const DEFAULT_SETTINGS = {
  theme:"light", fontSize:"16", reduceMotion:false, studySearchHistory:true,
  practice:{
    instantFeedback:true, showExplanation:true, autoCollectWrong:true,
    shuffleQuestions:false, shuffleOptions:false, layout:"all",
    useTimer:false, allowRetry:true, showNav:true
  },
  exam:{
    duration:60, shuffleQuestions:true, shuffleOptions:true, layout:"single", detectSwitch:true,
    tabSwitchLimit:3, tabSwitchAction:"remind", disableCopy:true, disableRightClick:true,
    autoSubmitOnTimeout:true, warnMinutes:5, resumeEnabled:true, showNav:true,
    notice:true, confirmSubmit:true, fullscreen:false, showProgress:true
  },
  grading:{
    fillIgnoreCase:true, fillIgnoreSpace:true, fillFullWidth:true, fillPartialScore:true,
    multiPartialScore:false, judgeAcceptAB:true,
    shortMode:"auto", shortGiveMode:"ratio", shortPassRatio:60,
    keywordSplit:"auto",
    aiFill:false, aiShort:false, aiReviewMode:"rescue"
  },
  wrong:{ autoCollect:true, maxItems:1000, dedupe:true },
  sync:{ enabled:false, provider:"icloud", mode:"auto", root:"智阅题库", auto:false,
         davBase:"", davUser:"", davRoot:"zhiyue-tiku", davProxy:"" },
  ai:{ format:"openai", base:"", model:"", temperature:0.3, shareHistory:false, system:"你是一位耐心严谨的老师。请围绕用户给出的题目讲解：先点明考点，再逐步推理，最后总结易错点。用简洁的中文回答用户的追问。" },
  backup:{ autoEnabled:false, keepCount:3 },
  bank:{ keepAnswersInExport:true }
};
function defaultV16(){
  return {
    questionSchemaVersion:1,
    assets:{ assetSchemaVersion:1, items:[] },
    knowledge:{ knowledgeSchemaVersion:1, points:[], links:{} },
    aiAnalyses:[],
    examPlans:{ examPlanSchemaVersion:1, plans:[], activePlanId:"" },
    notifications:defaultNotificationsWeb(),
    questionMerges:{},
    importTemplates:{}
  };
}
function defaultDB(){
  return Object.assign({ version:2, papers:[], wrong:[], records:[], chats:{}, settings:clone(DEFAULT_SETTINGS), stats:{ totalAttempts:0, totalAnswered:0 }, study:defaultStudy() }, defaultV16());
}
function mergeDeep(base, over){
  if(over === null || over === undefined) return base;
  if(Array.isArray(base) || typeof base !== "object") return over;
  const out = Object.assign({}, base);
  for(const k in over){
    if(over[k] && typeof over[k] === "object" && !Array.isArray(over[k]) && base[k] && typeof base[k] === "object") out[k] = mergeDeep(base[k], over[k]);
    else if(over[k] !== undefined) out[k] = over[k];
  }
  return out;
}
let DB = null;
function loadDB(){
  let raw = null;
  try{ raw = store.get(KEY.db) }catch(e){ raw = null }
  let parsed = null;
  if(raw){ try{ parsed = JSON.parse(raw) }catch(e){ parsed = null } }
  DB = parsed ? mergeDeep(defaultDB(), parsed) : defaultDB();
  if(!DB.settings) DB.settings = clone(DEFAULT_SETTINGS);
  DB.settings = mergeDeep(clone(DEFAULT_SETTINGS), DB.settings);
  // 部署到网站后端时，默认把数据保存在网站后端（老版本默认值是 iCloud，一次性迁移）
  if(davIsWebPage() && DB.settings && DB.settings.sync && !DB.settings.sync.siteServerDefault){
    if(!DB.settings.sync.provider || DB.settings.sync.provider === "icloud"){
      DB.settings.sync.provider = "server";
      DB.settings.sync.enabled = true;
      DB.settings.sync.auto = true;
    }
    DB.settings.sync.siteServerDefault = true;
  }
  if(!Array.isArray(DB.papers)) DB.papers = [];
  if(!Array.isArray(DB.wrong)) DB.wrong = [];
  if(!Array.isArray(DB.records)) DB.records = [];
  if(!DB.chats || typeof DB.chats !== "object" || Array.isArray(DB.chats)) DB.chats = {};
  DB.study = normalizeStudy(DB.study);
  normalizeV16Web();
  return DB;
}
let SAVE_TIMER = null;
function saveDB(immediate){
  if(!DB) return false;
  const flush = () => {
    // 多标签并发：若远端已有更新版本，先合并其新增/较新数据，避免整库覆盖丢失
    try{
      const rawRemote = store.get(KEY.db);
      if(rawRemote){
        const remote = JSON.parse(rawRemote);
        const rv = (remote && remote._meta && +remote._meta.version) || 0;
        const lv = (DB._meta && +DB._meta.version) || 0;
        if(rv > lv){
          mergeRemoteIntoLocalDBWeb(remote);
          DB._meta = Object.assign({}, DB._meta || {}, { version: rv });
        }
      }
    }catch(e){}
    const meta = (DB._meta && typeof DB._meta === "object") ? DB._meta : { version:0, writerId:"", ts:0 };
    DB._meta = { version:(+meta.version || 0) + 1, writerId:TAB_ID, ts:Date.now() };
    const ok = store.set(KEY.db, JSON.stringify(DB));
    if(!ok) toast("存储空间不足，部分数据可能未保存","bad");
    try{ if(typeof broadcastDBChange === "function") broadcastDBChange(DB._meta) }catch(e){}
    try{ if(typeof queueSyncUpload === "function") queueSyncUpload(); }catch(e){}
    try{ if(typeof scheduleAutoBackupWeb === "function") scheduleAutoBackupWeb() }catch(e){}
    return ok;
  };
  if(immediate) return flush();
  clearTimeout(SAVE_TIMER);
  SAVE_TIMER = setTimeout(flush, 220);
  return true;
}
const S = () => DB.settings;
const cfg = (path) => getPath(DB.settings, path);
function setCfg(path, v){ setPath(DB.settings, path, v); saveDB(); return v }

/* ========== 2. 解析导入层（JSON / CSV / 容错别名） ========== */
const TYPE_ALIAS = {
  single:"single", singlechoice:"single", single_choice:"single", radio:"single", onechoice:"single",
  "单选":"single", "单选题":"single", "单项选择题":"single", "1":"single",
  multi:"multi", multiple:"multi", multiplechoice:"multi", multichoice:"multi", checkbox:"multi", multipleresponse:"multi",
  "多选":"multi", "多选题":"multi", "多项选择题":"multi", "2":"multi",
  judge:"judge", judgesingle:"judge", judgement:"judge", judgment:"judge", truefalse:"judge", tf:"judge", boolean:"judge",
  "判断":"judge", "判断题":"judge", "是非题":"judge", "对错":"judge", "3":"judge",
  fill:"fill", fillinblank:"single_placeholder", blank:"fill", cloze:"fill", fillblank:"fill", shortfill:"fill",
  "填空":"fill", "填空题":"fill", "4":"fill",
  shortanswer:"short_answer", shortanswers:"short_answer", short:"short_answer", essay:"short_answer", qa:"short_answer",
  questionanswer:"short_answer", subjective:"short_answer", answer:"short_answer", discuss:"short_answer",
  "简答":"short_answer", "简答题":"short_answer", "问答":"short_answer", "问答题":"short_answer",
  "论述":"short_answer", "论述题":"short_answer", "主观题":"short_answer", "5":"short_answer"
};
TYPE_ALIAS["fillinblank"] = "fill";
const FIELD_ALIAS = {
  id:["id","qid","no","num","number","编号","题号","序号","index"],
  type:["type","qtype","questiontype","kind","题型","类型","题目类型"],
  question:["question","title","content","stem","text","body","q","题干","题目","题目内容","内容"],
  options:["options","option","choices","choice","selects","items","选项","备选答案"],
  answer:["answer","ans","correct","correctanswer","rightanswer","key","solution","result","答案","正确答案","参考答案","标准答案"],
  score:["score","point","points","value","mark","marks","分值","分数","得分","每题分值"],
  explanation:["explanation","explain","analysis","remark","note","comment","describe","解析","答案解析","分析","备注"],
  tags:["tags","tag","chapter","category","label","labels","knowledge","point","标签","章节","分类","知识点","考点"]
};
function keyMap(o){
  const m = {};
  if(!o || typeof o !== "object") return m;
  for(const k of Object.keys(o)){
    const nk = String(k).trim().toLowerCase().replace(/[\s_\-（）()\[\]【】]/g,"");
    if(nk) m[nk] = o[k];
  }
  return m;
}
function pickF(o, names){
  const m = keyMap(o);
  for(const n of names){
    const nk = String(n).toLowerCase().replace(/[\s_\-]/g,"");
    if(m[nk] !== undefined && m[nk] !== null && m[nk] !== "") return m[nk];
  }
  return undefined;
}
function stripOptPrefix(s){
  let t = String(s ?? "").trim();
  t = t.replace(/^\s*[\(（【\[]\s*[A-Za-z0-9]{1,3}\s*[\)）】\]]\s*[\.、．:：]?\s*/, "");
  t = t.replace(/^\s*[A-Za-z]\s*[\.、．:：\)）\-—]\s*/, "");
  t = t.replace(/^\s*\d{1,2}\s*[\.、]\s+/, "");
  return t.trim();
}
function normType(raw, hasOptions, answerRaw){
  const s = String(raw ?? "").trim().toLowerCase().replace(/[\s_\-（）()]/g,"");
  if(s && TYPE_ALIAS[s]) return TYPE_ALIAS[s];
  const ans = String(answerRaw ?? "").trim();
  const letters = uniq((ans.toUpperCase().match(/[A-Z]/g) || [])).join("");
  if(hasOptions){
    if(!letters) return "single";
    return letters.length > 1 ? "multi" : "single";
  }
  if(normJudge(ans, true) !== null && ans.length <= 6) return "judge";
  if(!ans) return "single";
  if(ans.length <= 24 && !/[。；;]/.test(ans)) return "fill";
  return "short_answer";
}
function normOptions(raw){
  let arr = [];
  if(Array.isArray(raw)){
    arr = raw.map(x => (x && typeof x === "object")
      ? (x.text ?? x.content ?? x.value ?? x.label ?? x.title ?? x.name ?? (x.option ?? ""))
      : x);
  } else if(raw && typeof raw === "object"){
    const ks = Object.keys(raw).sort((a,b)=>{
      const na = parseInt(a.replace(/[^0-9]/g,""),10), nb = parseInt(b.replace(/[^0-9]/g,""),10);
      if(!isNaN(na) && !isNaN(nb)) return na-nb;
      return a.toUpperCase() < b.toUpperCase() ? -1 : 1;
    });
    arr = ks.map(k => raw[k]);
  } else if(typeof raw === "string"){
    const s = raw.trim();
    if(!s) arr = [];
    else if(/[;；]/.test(s)) arr = s.split(/[;；]/);
    else if(/\n/.test(s)) arr = s.split(/\n/);
    else if(/[|｜]/.test(s)) arr = s.split(/[|｜]/);
    else arr = [s];
  }
  return arr.map(x => stripOptPrefix(x)).filter(x => x !== "");
}
function normJudge(v, acceptAB){
  let s = String(v ?? "").trim();
  if(!s) return null;
  s = s.replace(/^[AaBb][\.、．:：\)）]\s*/, "").replace(/[。.!！\s]+$/,"");
  const t = s.toLowerCase();
  const T = ["true","t","1","yes","y","对","正确","√","是","right","ok","对的","是正确","正确。"];
  const F = ["false","f","0","no","n","错","错误","×","✗","✘","否","不正确","不对","错。","x"];
  if(T.includes(t) || T.includes(s)) return true;
  if(F.includes(t) || F.includes(s)) return false;
  if(acceptAB !== false && /^[Aa]$/.test(s)) return true;
  if(acceptAB !== false && /^[Bb]$/.test(s)) return false;
  return null;
}
function lettersFromAnswer(raw, options){
  const opts = Array.isArray(options) ? options.map(o => String(o ?? "")) : [];
  const s = String(raw ?? "").trim();
  if(!s) return "";
  const pureLetters = /^[A-Za-z]+$/.test(s);
  const isLetterList = /^[A-Za-z](\s*[,，、;；|\/\s]\s*[A-Za-z])*$/;
  if(pureLetters || isLetterList.test(s)){
    const L = uniq(s.toUpperCase().replace(/[^A-Z]/g,"").split(""));
    if(!opts.length) return L.sort().join("");
    if(pureLetters){
      const ex = opts.findIndex(o => o.trim().toLowerCase() === s.toLowerCase());
      if(ex >= 0) return LETTERS[ex];
    }
    if(L.length && L.every(c => LETTERS.indexOf(c) >= 0 && LETTERS.indexOf(c) < opts.length)) return L.sort().join("");
    return "";
  }
  if(!opts.length) return "";
  const parts = s.split(/[,，、;；|\n]+/).map(x => stripOptPrefix(x).trim()).filter(Boolean);
  const out = [];
  for(const p of parts){
    let i = opts.findIndex(o => o.trim() === p);
    if(i < 0){
      const np = normFillLite(p);
      i = opts.findIndex(o => normFillLite(o) === np);
    }
    if(i < 0){
      const np = normFillLite(p);
      let best = -1, bestLen = 0;
      if(np) opts.forEach((o, oi) => {
        const no = normFillLite(o);
        if(!no) return;
        if(no.includes(np) || np.includes(no)){
          const len = Math.min(no.length, np.length);
          if(len > bestLen){ bestLen = len; best = oi }
        }
      });
      i = best;
    }
    if(i >= 0) out.push(LETTERS[i]);
  }
  return uniq(out).sort().join("");
}
function normFillLite(s){
  return String(s ?? "").toLowerCase().replace(/[\s\u3000。，、；：！？“”‘’（）()\.]/g,"");
}
function normAnswer(type, raw, options){
  if(raw === undefined || raw === null) return "";
  if(Array.isArray(raw)){
    if(type === "fill") return raw.map(x => String(x ?? "").trim()).join("||");
    if(type === "short_answer") return raw.map(x => String(x ?? "").trim()).filter(Boolean).join("|");
    return raw.map(x => String(x ?? "").trim()).filter(Boolean).join(type === "multi" ? "" : "|");
  }
  if(typeof raw === "object"){
    const vals = Object.values(raw).map(x => String(x ?? "").trim()).filter(Boolean);
    return vals.join(type === "multi" ? "" : "|");
  }
  if(typeof raw === "boolean") return raw ? "true" : "false";
  const s = String(raw).trim();
  if(type === "single"){
    const L = lettersFromAnswer(s, options);
    return L ? L.charAt(0) : s;
  }
  if(type === "multi"){
    const L = lettersFromAnswer(s, options);
    return L || s;
  }
  if(type === "judge"){
    const b = normJudge(s, true);
    return b === null ? s : (b ? "true" : "false");
  }
  return s;
}
function normTags(raw){
  if(!raw) return [];
  if(Array.isArray(raw)) return raw.map(x => String(x).trim()).filter(Boolean);
  return String(raw).split(/[;；|,，、\n\/]+/).map(x => x.trim()).filter(Boolean);
}
function toNum(v, dflt){
  if(v === undefined || v === null || v === "") return dflt;
  const n = parseFloat(String(v).replace(/[^0-9.\-]/g,""));
  return isNaN(n) ? dflt : n;
}
function normQuestion(raw, idx){
  const warns = [];
  const o = (raw && typeof raw === "object") ? raw : { question:String(raw ?? "") };
  const rawOpts = pickF(o, FIELD_ALIAS.options);
  const opts = normOptions(rawOpts);
  const rawType = pickF(o, FIELD_ALIAS.type);
  const rawAns = pickF(o, FIELD_ALIAS.answer);
  let type = normType(rawType, opts.length > 0, rawAns);
  const qText = String(pickF(o, FIELD_ALIAS.question) ?? "").trim();
  let answer = normAnswer(type, rawAns, opts);
  if(!qText) warns.push("第 " + (idx+1) + " 题缺少题干，已跳过");
  if((type === "single" || type === "multi") && opts.length < 2) warns.push("「" + (qText.slice(0,14) || ("第"+(idx+1)+"题")) + "」选项少于 2 个");
  if(type === "single" && answer.length > 1){ answer = answer.charAt(0); warns.push("单选题答案取首字母：" + answer) }
  if(type === "multi" && answer.length < 2) warns.push("多选题答案只有 1 个字母，请确认");
  if(!answer) warns.push("「" + (qText.slice(0,14) || ("第"+(idx+1)+"题")) + "」缺少答案");
  let id = String(pickF(o, FIELD_ALIAS.id) ?? "").trim() || ("q" + pad2(idx+1) + "_" + Math.random().toString(36).slice(2,6));
  return {
    q:{
      id, type, question:qText,
      options:(type === "single" || type === "multi") ? opts : [],
      answer, score:toNum(pickF(o, FIELD_ALIAS.score), 5),
      explanation:String(pickF(o, FIELD_ALIAS.explanation) ?? "").trim(),
      tags:normTags(pickF(o, FIELD_ALIAS.tags))
    },
    warns
  };
}
function extractPapers(data){
  const out = [];
  const pushPaper = (obj, fallbackTitle) => {
    if(Array.isArray(obj)) { if(obj.length) out.push({ title:fallbackTitle, duration:0, description:"", raw:obj }); return }
    if(!obj || typeof obj !== "object") return;
    const qs = pickF(obj, ["questions","questionlist","题目","试题","items","list","data","questions_list","content"])
            ?? (obj.question ? [obj] : []);
    if(Array.isArray(qs) && qs.length) out.push({
      title:String(pickF(obj, ["title","name","papertitle","papername","试卷名","试卷","名称","标题"]) ?? fallbackTitle ?? "").trim(),
      duration:toNum(pickF(obj, ["duration","durationminutes","time","timelimit","时长","考试时长","分钟"]), 0),
      totalScore:toNum(pickF(obj, ["totalscore","score","fullscore","total","总分","满分"]), 0),
      description:String(pickF(obj, ["description","desc","remark","说明","描述"]) ?? "").trim(),
      raw:qs
    });
  };
  if(Array.isArray(data)){
    if(data.length && data[0] && typeof data[0] === "object" &&
       (pickF(data[0], ["questions","题目","试题","items"]) || pickF(data[0],["title","name","试卷名","名称"])) &&
       !pickF(data[0], ["question","题干","题目内容","type","题型"])){
      data.forEach((p,i) => pushPaper(p, "试卷 " + (i+1)));
    } else pushPaper(data, "未命名试卷");
    return out;
  }
  if(data && typeof data === "object"){
    const plist = pickF(data, ["papers","paperlist","试卷列表","试卷","exams","examlist","paper"]);
    if(Array.isArray(plist) && plist.length){ plist.forEach((p,i)=>pushPaper(p,"试卷 "+(i+1))); return out }
    const direct = pushPaper(data, "未命名试卷");
    if(out.length) return out;
    const anyArr = Object.values(data).find(v => Array.isArray(v) && v.length && v[0] && typeof v[0] === "object");
    if(anyArr) pushPaper(anyArr, String(data.title ?? data.name ?? "未命名试卷"));
    return out;
  }
  return out;
}
function parseJSONText(text){
  const t = String(text).trim().replace(/^\uFEFF/,"");
  try{ return { ok:true, data:JSON.parse(t) } }
  catch(e){
    const fixed = t.replace(/,\s*([}\]])/g,"$1");
    try{ return { ok:true, data:JSON.parse(fixed), note:"已自动修正末尾多余逗号" } }
    catch(e2){ return { ok:false, error:"JSON 解析失败：" + e.message } }
  }
}
function csvSplit(text, delim){
  const rows = []; let row = [], cur = "", inQ = false;
  for(let i=0;i<text.length;i++){
    const c = text[i];
    if(inQ){
      if(c === '"'){ if(text[i+1] === '"'){ cur += '"'; i++ } else inQ = false }
      else cur += c;
    } else {
      if(c === '"') inQ = true;
      else if(c === delim){ row.push(cur); cur = "" }
      else if(c === "\n"){ row.push(cur); cur = ""; rows.push(row); row = [] }
      else if(c === "\r"){}
      else cur += c;
    }
  }
  if(cur !== "" || row.length){ row.push(cur); rows.push(row) }
  return rows.filter(r => r.some(c => String(c).trim() !== ""));
}
function detectDelim(headerLine){
  let best = ",", bestN = -1;
  for(const d of [",",";","\t","|","，"]){
    let n = 0, inQ = false;
    for(let i=0;i<headerLine.length;i++){
      const c = headerLine[i];
      if(c === '"') inQ = !inQ;
      else if(c === d && !inQ) n++;
    }
    if(n > bestN){ bestN = n; best = d }
  }
  return bestN > 0 ? best : ",";
}
const CSV_HEADER_MAP = {
  paper:"paper", paperid:"paper", 试卷:"paper", 试卷编号:"paper", 分组:"paper", 类别:"paper",
  papertitle:"paper_title", title:"paper_title", name:"paper_title", 试卷名:"paper_title", 试卷标题:"paper_title", 试卷名称:"paper_title", 标题:"paper_title",
  duration:"duration", durationminutes:"duration", time:"duration", 时长:"duration", 考试时长:"duration", 分钟:"duration",
  id:"id", qid:"id", no:"id", 编号:"id", 题号:"id", 序号:"id",
  type:"type", qtype:"type", 类型:"type", 题型:"type", 题目类型:"type",
  question:"question", content:"question", stem:"question", 题目:"question", 题干:"question", 题目内容:"question", 内容:"question",
  options:"options", choices:"options", 选项:"options", 备选答案:"options",
  answer:"answer", correct:"answer", key:"answer", 答案:"answer", 正确答案:"answer", 参考答案:"answer", 标准答案:"answer",
  score:"score", points:"score", 分值:"score", 分数:"score", 每题分值:"score",
  explanation:"explanation", analysis:"explanation", remark:"explanation", 解析:"explanation", 答案解析:"explanation", 分析:"explanation", 备注:"explanation",
  tags:"tags", tag:"tags", chapter:"tags", category:"tags", 标签:"tags", 章节:"tags", 分类:"tags", 知识点:"tags"
};
function parseCSVText(text){
  const t = String(text).replace(/^\uFEFF/,"");
  const lines = t.split(/\r?\n/).filter(l => l.trim() !== "");
  if(!lines.length) return { ok:false, error:"CSV 内容为空" };
  const delim = detectDelim(lines[0]);
  const rows = csvSplit(t, delim);
  if(rows.length < 2) return { ok:false, error:"CSV 至少需要表头行和一行数据（识别到的分隔符：" + JSON.stringify(delim) + "）" };
  const head = rows[0].map(h => {
    const nk = String(h).trim().toLowerCase().replace(/[\s_\-（）()\[\]【】]/g,"");
    return CSV_HEADER_MAP[nk] || CSV_HEADER_MAP[String(h).trim()] || nk;
  });
  const groups = new Map();
  const warns = [];
  for(let r=1;r<rows.length;r++){
    const obj = {};
    head.forEach((h,i) => { if(h) obj[h] = (rows[r][i] ?? "").trim() });
    if(!obj.question && !obj.type && !obj.answer){ warns.push("第 " + (r+1) + " 行为空或缺少关键列，已跳过"); continue }
    const gk = obj.paper || obj.paper_title || "_default";
    if(!groups.has(gk)) groups.set(gk, { title:obj.paper_title || (obj.paper && obj.paper !== "_default" ? obj.paper : "未命名试卷"), duration:toNum(obj.duration,0), questions:[] });
    const g = groups.get(gk);
    if(obj.paper_title && (!g.title || g.title === "未命名试卷")) g.title = obj.paper_title;
    if(!g.duration && obj.duration) g.duration = toNum(obj.duration,0);
    g.questions.push(obj);
  }
  const papers = Array.from(groups.values()).map(g => ({ title:g.title, duration:g.duration, description:"", raw:g.questions }));
  if(!papers.length) return { ok:false, error:"CSV 未解析出任何题目" };
  return { ok:true, papers, delim, warns, head };
}
async function readTextFile(file){
  const buf = await file.arrayBuffer();
  for(const enc of ["utf-8","gbk","big5","shift_jis"]){
    try{
      const d = new TextDecoder(enc, { fatal:true });
      const s = d.decode(buf);
      if(!s.includes("\uFFFD")) return { text:s, enc };
    }catch(e){}
  }
  return { text:new TextDecoder("utf-8").decode(buf), enc:"utf-8" };
}
function importFromText(text, filename){
  const res = { papers:[], warnings:[], error:null, format:"" };
  const t = String(text ?? "").trim();
  if(!t) { res.error = "文件内容为空"; return res }
  const looksJSON = t[0] === "{" || t[0] === "[";
  if(looksJSON || /\.json$/i.test(filename || "")){
    const p = parseJSONText(t);
    if(!p.ok){ res.error = p.error; return res }
    res.format = "JSON";
    if(p.note) res.warnings.push(p.note);
    const rawPapers = extractPapers(p.data);
    if(!rawPapers.length){ res.error = "未在 JSON 中找到题目数组（需为 questions/papers 字段或顶层数组）"; return res }
    res.papers = rawPapers;
    return res;
  }
  const p = parseCSVText(t);
  if(!p.ok){ res.error = p.error; return res }
  res.format = "CSV";
  res.warnings.push(...(p.warns || []));
  res.papers = p.papers;
  return res;
}
function buildPapers(parsed){
  const out = [];
  (parsed.papers || []).forEach((rp, pi) => {
    const questions = [];
    (rp.raw || []).forEach((rq, qi) => {
      const { q, warns } = normQuestion(rq, qi);
      if(!q.question) return;
      questions.push(q);
      parsed.warnings.push(...warns);
    });
    if(!questions.length){ parsed.warnings.push("「" + (rp.title || ("试卷"+(pi+1))) + "」没有有效题目，已跳过"); return }
    const total = sum(questions.map(q => q.score));
    out.push({
      id:uid("paper"), title:rp.title || ("未命名试卷 " + (pi+1)),
      duration:rp.duration > 0 ? rp.duration : (S().exam.duration || 60),
      totalScore:rp.totalScore > 0 ? rp.totalScore : total,
      description:rp.description || "",
      createdAt:now(), source:parsed.format || "",
      questions
    });
  });
  return out;
}

/* ========== 3. 批改引擎 ========== */
function fullWidthToHalf(s){
  return String(s ?? "").replace(/[\uFF01-\uFF5E]/g, c => String.fromCharCode(c.charCodeAt(0) - 0xFEE0)).replace(/\u3000/g," ");
}
function normFillText(s){
  const g = S().grading || {};
  let t = String(s ?? "");
  if(g.fillFullWidth !== false) t = fullWidthToHalf(t);
  t = t.replace(/[。，、；：！？“”‘’（）《》【】]/g, m => ({"，":",","。":".","；":";","：":":","！":"!","？":"?","（":"(","）":")","《":"<","》":">","【":"[","】":"]","“":'"',"”":'"',"‘":"'","’":"'","、":","}[m] || m));
  if(g.fillIgnoreSpace !== false) t = t.replace(/[\s\u3000]+/g,""); else t = t.replace(/\s+/g," ").trim();
  if(g.fillIgnoreCase !== false) t = t.toLowerCase();
  return t.trim();
}
function splitKeywords(ans){
  const mode = (S().grading || {}).keywordSplit || "auto";
  const s = String(ans ?? "");
  if(mode === "pipe") return s.split(/[|｜]/).map(x=>x.trim()).filter(Boolean);
  if(mode === "sentence") return s.split(/[;；\n]/).map(x=>x.trim()).filter(Boolean);
  let parts = s.split(/[|｜;；、\n]+/).map(x => x.trim()).filter(Boolean);
  if(parts.length <= 1) parts = s.split(/[,，]+/).map(x=>x.trim()).filter(Boolean);
  return parts.length ? parts : [s.trim()].filter(Boolean);
}
function blankCount(q){
  const a = String(q.answer ?? "");
  return Math.max(1, a.split("||").length);
}
/* 统一批改入口 */
function gradeOne(q, userAnswer){
  const g = (DB && DB.settings && DB.settings.grading) || {};
  const full = toNum(q.score, 5);
  const type = q.type;
  const R = { full, got:0, correct:false, ratio:0, needManual:false, partial:false,
              userDisplay:"", answerDisplay:"", note:"", matched:[], missing:[] };
  const answered = userAnswer !== undefined && userAnswer !== null &&
    (Array.isArray(userAnswer) ? userAnswer.some(x => String(x ?? "").trim() !== "") : String(userAnswer).trim() !== "");
  if(!answered){
    R.userDisplay = "（未作答）";
    R.answerDisplay = displayAnswer(q);
    R.note = "未作答";
    if(type === "short_answer" && g.shortMode === "manual"){ R.needManual = true; R.correct = null }
    return R;
  }
  if(type === "single"){
    const ua = lettersFromAnswer(userAnswer, q.options || []);
    const ca = lettersFromAnswer(q.answer, q.options || []);
    R.userDisplay = ua || String(userAnswer);
    R.answerDisplay = ca || String(q.answer);
    R.correct = !!ua && ua === ca;
    R.ratio = R.correct ? 1 : 0;
    R.got = R.correct ? full : 0;
  } else if(type === "multi"){
    const ua = (lettersFromAnswer(userAnswer, q.options || []) || "").split("");
    const ca = (lettersFromAnswer(q.answer, q.options || []) || "").split("");
    R.userDisplay = ua.join("") || String(userAnswer);
    R.answerDisplay = ca.join("") || String(q.answer);
    const allRight = ua.every(x => ca.includes(x));
    if(ua.length && ua.length === ca.length && allRight){
      R.correct = true; R.got = full; R.ratio = 1;
    } else if(g.multiPartialScore && ua.length && allRight){
      R.correct = false; R.partial = true;
      R.ratio = 0.5; R.got = round05(full / 2);
      R.note = "漏选，得一半分（可在设置中关闭）";
    } else {
      R.correct = false; R.got = 0; R.ratio = 0;
      R.missing = ca.filter(x => !ua.includes(x));
      R.note = ua.some(x => !ca.includes(x)) ? "含错选" : "漏选";
    }
  } else if(type === "judge"){
    const ua = normJudge(userAnswer, g.judgeAcceptAB !== false);
    const ca = normJudge(q.answer, g.judgeAcceptAB !== false);
    R.userDisplay = ua === null ? String(userAnswer) : (ua ? "正确" : "错误");
    R.answerDisplay = ca === null ? String(q.answer) : (ca ? "正确" : "错误");
    R.correct = (ua !== null && ca !== null && ua === ca);
    R.got = R.correct ? full : 0; R.ratio = R.correct ? 1 : 0;
  } else if(type === "fill"){
    const blanks = String(q.answer ?? "").split("||");
    const uArr = Array.isArray(userAnswer) ? userAnswer : String(userAnswer ?? "").split("||");
    R.userDisplay = uArr.map(x => String(x ?? "").trim()).join(" ／ ") || "（未作答）";
    R.answerDisplay = blanks.map(b => b.split("|").join(" 或 ")).join(" ／ ");
    let hit = 0;
    blanks.forEach((b, i) => {
      const alts = b.split("|").map(x => normFillText(x)).filter(x => x !== "");
      const u = normFillText(uArr[i] ?? "");
      let ok = u !== "" && alts.some(a => a === u);
      if(!ok && g.fillLoose && u !== "") ok = alts.some(a => a.length >= 2 && (u.includes(a) || a.includes(u)));
      if(ok) hit++;
    });
    R.ratio = blanks.length ? hit / blanks.length : 0;
    R.correct = hit === blanks.length;
    R.got = R.correct ? full : (g.fillPartialScore === false ? 0 : round05(full * R.ratio));
    if(!R.correct && hit > 0) R.note = "答对 " + hit + "/" + blanks.length + " 空";
  } else if(type === "short_answer"){
    const text = String(userAnswer ?? "");
    R.userDisplay = text;
    R.answerDisplay = String(q.answer ?? "");
    if(g.shortMode === "manual"){
      R.needManual = true; R.correct = null; R.got = 0; R.ratio = 0;
      R.note = "简答题待人工批阅";
      const kws = splitKeywords(q.answer);
      R.matched = kws.filter(k => text.toLowerCase().includes(k.toLowerCase()));
      R.missing = kws.filter(k => !R.matched.includes(k));
      return R;
    }
    const kws = splitKeywords(q.answer);
    const low = text.toLowerCase();
    R.matched = kws.filter(k => k && low.includes(k.toLowerCase()));
    R.missing = kws.filter(k => !R.matched.includes(k));
    R.ratio = kws.length ? R.matched.length / kws.length : 0;
    if(g.shortGiveMode === "threshold"){
      R.got = (R.ratio * 100 >= toNum(g.shortPassRatio, 60)) ? full : 0;
    } else {
      R.got = round05(full * R.ratio);
    }
    R.correct = R.got >= full * 0.6;
    R.note = kws.length ? ("命中关键词 " + R.matched.length + "/" + kws.length) : "";
  } else {
    R.userDisplay = String(userAnswer ?? ""); R.answerDisplay = String(q.answer ?? "");
    R.correct = normFillText(userAnswer) === normFillText(q.answer);
    R.got = R.correct ? full : 0; R.ratio = R.correct ? 1 : 0;
  }
  return R;
}
function displayAnswer(q){
  if(q.type === "judge"){ const b = normJudge(q.answer, true); return b === null ? String(q.answer ?? "") : (b ? "正确" : "错误") }
  if(q.type === "fill") return String(q.answer ?? "").split("||").map(b => b.split("|").join(" 或 ")).join(" ／ ");
  return String(q.answer ?? "");
}
function gradePaper(questions, answers){
  const details = questions.map((q, i) => {
    const r = gradeOne(q, answers[i]);
    return Object.assign({ index:i, id:q.id, type:q.type, question:q.question }, r);
  });
  const auto = details.filter(d => !d.needManual);
  return {
    details,
    fullScore:sum(details.map(d => d.full)),
    gotScore:round1(sum(details.map(d => d.got))),
    autoFull:sum(auto.map(d => d.full)),
    autoGot:round1(sum(auto.map(d => d.got))),
    pending:details.filter(d => d.needManual).length,
    correctCount:details.filter(d => d.correct === true).length,
    wrongCount:details.filter(d => d.correct === false).length
  };
}
/* ========== 4. UI 基础设施 ========== */
const $view = document.getElementById("view");
const $modalRoot = document.getElementById("modal-root");
const $toastRoot = document.getElementById("toast-root");
const $topbar = document.getElementById("topbar");
const $tabbar = document.getElementById("tabbar");

function toast(msg, type, ms){
  const el = document.createElement("div");
  el.className = "toast" + (type ? " " + type : "");
  el.textContent = String(msg);
  $toastRoot.appendChild(el);
  while($toastRoot.children.length > 3) $toastRoot.firstChild.remove();
  setTimeout(() => {
    el.style.transition = "all .25s"; el.style.opacity = "0"; el.style.transform = "translateY(-10px)";
    setTimeout(() => el.remove(), 260);
  }, ms || 2300);
}
function modal(opts){
  const o = Object.assign({ title:"", body:"", footer:"", wide:false, closeOnBg:true }, opts);
  $modalRoot.innerHTML =
    '<div class="modal-bg"></div>' +
    '<div class="modal' + (o.wide ? " wide" : "") + '" role="dialog" aria-modal="true">' +
      '<div class="modal-h"><b>' + esc(o.title) + '</b><button class="icon-btn" data-close aria-label="关闭">✕</button></div>' +
      '<div class="modal-b">' + o.body + '</div>' +
      (o.footer ? '<div class="modal-f">' + o.footer + '</div>' : "") +
    '</div>';
  $modalRoot.classList.add("on");
  const close = () => { $modalRoot.classList.remove("on"); $modalRoot.innerHTML = ""; document.removeEventListener("keydown", onKey) };
  const onKey = e => { if(e.key === "Escape" && o.closeOnBg) close() };
  document.addEventListener("keydown", onKey);
  $modalRoot.querySelector(".modal-bg").onclick = () => { if(o.closeOnBg) close() };
  $modalRoot.querySelectorAll("[data-close]").forEach(b => b.onclick = close);
  const root = $modalRoot.querySelector(".modal");
  if(o.onMount) o.onMount(root, close);
  return close;
}
function confirmBox(o){
  o = o || {};
  return new Promise(resolve => {
    modal({
      title:o.title || "请确认", closeOnBg:false,
      body:'<div style="font-size:.92rem;line-height:1.8">' + (o.html || esc(o.text || "")) + '</div>',
      footer:'<button class="btn g" data-no>' + esc(o.cancelText || "取消") + '</button>' +
             '<button class="btn ' + (o.danger ? "d" : "p") + '" data-yes>' + esc(o.okText || "确定") + '</button>',
      onMount(root, close){
        root.querySelector("[data-no]").onclick = () => { close(); resolve(false) };
        root.querySelector("[data-yes]").onclick = () => { close(); resolve(true) };
      }
    });
  });
}
function promptBox(o){
  o = o || {};
  return new Promise(resolve => {
    modal({
      title:o.title || "请输入",
      body:'<div class="field"><label class="label">' + esc(o.label || "") + '</label>' +
           (o.multiline
             ? '<textarea class="textarea" id="pv" placeholder="' + esc(o.placeholder || "") + '">' + esc(o.value || "") + '</textarea>'
             : '<input class="input" id="pv" type="' + (o.password ? "password" : "text") + '" autocomplete="off" value="' + esc(o.value || "") + '" placeholder="' + esc(o.placeholder || "") + '">') +
           (o.hint ? '<div class="hint">' + o.hint + '</div>' : "") + '</div>',
      footer:'<button class="btn g" data-no>取消</button><button class="btn p" data-yes>' + esc(o.okText || "确定") + '</button>',
      onMount(root, close){
        const inp = root.querySelector("#pv");
        setTimeout(() => inp.focus(), 60);
        const ok = () => { close(); resolve(inp.value.trim()) };
        root.querySelector("[data-no]").onclick = () => { close(); resolve(null) };
        root.querySelector("[data-yes]").onclick = ok;
        inp.addEventListener("keydown", e => { if(e.key === "Enter" && !o.multiline){ e.preventDefault(); ok() } });
      }
    });
  });
}
const THEMES = [
  { id:"light",  name:"清新蓝白", c:["#eef2f8","#ffffff","#3b82f6","#6366f1"] },
  { id:"dark",   name:"暗夜护眼", c:["#0a0f1c","#141b2d","#5b9dff","#8b5cf6"] },
  { id:"sepia",  name:"纸质米黄", c:["#f3ece0","#fdfaf3","#b07d3c","#a4653c"] },
  { id:"green",  name:"抹茶清新", c:["#eef6f0","#ffffff","#2f9e63","#4bb37a"] },
  { id:"warm",   name:"暖阳橘调", c:["#fdf3ec","#fffdfb","#e07a3f","#e2a03f"] },
  { id:"purple", name:"深空紫夜", c:["#0d0a1a","#171229","#a78bfa","#ec4899"] },
  { id:"ocean",   name:"海盐蓝",   c:["#e9f1f9","#ffffff","#0e7490","#0ea5e9"] },
  { id:"sakura",  name:"樱花粉",   c:["#fdf1f4","#ffffff","#d6336c","#f472b6"] },
  { id:"nord",    name:"北境灰蓝", c:["#eceff4","#ffffff","#5e81ac","#88c0d0"] },
  { id:"forest",  name:"森野墨绿", c:["#0b1410","#12201a","#4ade80","#22c55e"] },
  { id:"midnight",name:"午夜纯黑", c:["#000000","#0b0b0d","#60a5fa","#a855f7"] },
  { id:"contrast",name:"高对比",   c:["#ffffff","#ffffff","#1d4ed8","#0f172a"] }
];
function applyTheme(){
  const t = S().theme || "light";
  document.documentElement.setAttribute("data-theme", t);
  const th = THEMES.find(x => x.id === t) || THEMES[0];
  const meta = document.querySelector('meta[name="theme-color"]');
  if(meta) meta.setAttribute("content", th.c[2]);
  document.documentElement.style.setProperty("--fs", (S().fontSize || "16") + "px");
  document.body.classList.toggle("no-motion", !!S().reduceMotion);
}
function cycleTheme(){
  const i = THEMES.findIndex(x => x.id === S().theme);
  const nx = THEMES[(i + 1) % THEMES.length];
  setCfg("theme", nx.id); applyTheme(); setActiveNav(CUR.route);
  toast("已切换到「" + nx.name + "」主题", "ok", 1500);
}
function setActiveNav(route){
  const map = { home:"home", import:"home", setup:"home", detail:"home", quiz:"home", result:"records",
                wrong:"wrong", records:"records", settings:"settings", editor:"home",
                search:"home", qdetail:"home", collections:"home", collection:"home", builder:"home", plan:"settings",
                review:"wrong", reviewSession:"wrong" };
  const key = map[route] || route;
  document.querySelectorAll("[data-nav]").forEach(b => {
    if(b.tagName === "BUTTON") b.classList.toggle("on", b.dataset.nav === key);
  });
}
/* ========== 5. 路由 ========== */
const ROUTES = {};
let CUR = { route:"home", params:{} };
function go(route, params){
  CUR = { route:route, params:params || {} };
  syncHash();
  render();
  window.scrollTo({ top:0, behavior:"auto" });
}
function render(){
  const focus = CUR.route === "quiz";
  document.body.classList.toggle("focus-mode", focus);
  document.body.classList.toggle("no-pad", focus);
  setActiveNav(CUR.route);
  const fn = ROUTES[CUR.route] || ROUTES.home;
  try{ fn(CUR.params) }
  catch(e){
    console.error(e);
    $view.innerHTML = '<div class="card pad"><div class="alert bad"><span class="ai">⚠️</span><div>页面渲染出错：' + esc(e.message) + '</div></div>' +
      '<button class="btn p" onclick="location.reload()">刷新页面</button></div>';
  }
}
/* ========== 6. 统计与公共片段 ========== */
function bankStats(){
  const qs = DB.papers.reduce((n,p) => n + p.questions.length, 0);
  const recs = DB.records || [];
  const graded = recs.filter(r => r.gotScore !== undefined && r.fullScore > 0);
  const avg = graded.length ? Math.round(sum(graded.map(r => r.gotScore / r.fullScore * 100)) / graded.length) : 0;
  return {
    papers:DB.papers.length, questions:qs, attempts:recs.length,
    wrong:DB.wrong.length, avg,
    lastAt:recs.length ? recs[recs.length-1].endTime : 0
  };
}
function typeCount(list){
  const m = {};
  (list || []).forEach(q => { m[q.type] = (m[q.type] || 0) + 1 });
  return TYPE_ORDER.filter(t => m[t]).map(t => ({ type:t, n:m[t] }));
}
function typeBadges(list){
  return typeCount(list).map(x => '<span class="badge ' + x.type + '">' + typeName(x.type) + " " + x.n + "</span>").join(" ");
}
function allTags(){
  const s = new Set();
  DB.papers.forEach(p => p.questions.forEach(q => (q.tags || []).forEach(t => s.add(t))));
  return Array.from(s).sort();
}
function findPaper(id){ return DB.papers.find(p => p.id === id) }
function emptyBox(icon, title, desc, btnHtml){
  return '<div class="empty"><div class="empty-i">' + icon + '</div><p style="font-weight:700;color:var(--text2)">' + esc(title) + '</p>' +
    (desc ? '<p>' + desc + '</p>' : "") + (btnHtml ? '<div style="margin-top:.9rem">' + btnHtml + '</div>' : "") + '</div>';
}
/* ========== 7. 示例题库（离线可用） ========== */
const DEMO_BANK = {
  papers:[
    { title:"【示例】数据结构 · 第一章测验", duration:20, description:"内置示例，覆盖五种题型，可直接删除。", questions:[
      { id:"d1", type:"single", question:"下列时间复杂度中，随 n 增长最快的是？", options:["O(log n)","O(n)","O(n log n)","O(n²)"], answer:"D", score:5, explanation:"n² 增长最快。", tags:["复杂度"] },
      { id:"d2", type:"single", question:"顺序表在第 i 个位置插入元素，平均移动元素个数为？", options:["n/2","(n-1)/2","n","0"], answer:"A", score:5, explanation:"平均移动 n/2 个。", tags:["线性表"] },
      { id:"d3", type:"multi", question:"以下属于线性结构的有？", options:["数组","链表","二叉树","栈","队列"], answer:"ABDE", score:6, explanation:"二叉树是非线性结构。", tags:["结构分类"] },
      { id:"d4", type:"judge", question:"队列是一种先进先出（FIFO）的线性表。", answer:"true", score:4, explanation:"正确。", tags:["栈与队列"] },
      { id:"d5", type:"judge", question:"链式存储的随机访问性能优于顺序存储。", answer:"false", score:4, explanation:"错误，链表需顺序遍历。", tags:["线性表"] },
      { id:"d6", type:"fill", question:"栈的两种基本操作是入栈和 ___ 。", answer:"出栈|弹栈|pop", score:4, explanation:"push / pop。", tags:["栈与队列"] },
      { id:"d7", type:"fill", question:"长度为 n 的有序数组二分查找，最坏比较次数量级为 ___ 。", answer:"log2n|log₂n|O(log n)", score:4, explanation:"量级 log₂n。", tags:["查找"] },
      { id:"d8", type:"short_answer", question:"简述二分查找（折半查找）的前提条件。", answer:"有序|顺序存储|随机访问|线性表", score:10, explanation:"① 有序；② 顺序存储支持随机访问；③ 线性表。", tags:["查找","简答"] }
    ]},
    { title:"【示例】计算机网络 · 期中模拟", duration:15, description:"演示「一个文件多套试卷」的导入效果。", questions:[
      { id:"n1", type:"single", question:"TCP 协议工作在 OSI 参考模型的哪一层？", options:["数据链路层","网络层","传输层","应用层"], answer:"C", score:5, explanation:"TCP/UDP 属传输层。", tags:["体系结构"] },
      { id:"n2", type:"multi", question:"下列属于私有 IP 地址的有？", options:["10.0.0.1","172.16.5.4","192.168.1.1","8.8.8.8"], answer:"ABC", score:6, explanation:"8.8.8.8 是公网地址。", tags:["网络层"] },
      { id:"n3", type:"judge", question:"UDP 提供面向连接的、可靠的数据传输服务。", answer:"false", score:4, explanation:"UDP 无连接、不可靠。", tags:["传输层"] },
      { id:"n4", type:"fill", question:"IP 地址 192.168.1.100/24 的子网掩码是 ___ 。", answer:"255.255.255.0", score:4, explanation:"/24 → 255.255.255.0。", tags:["网络层"] },
      { id:"n5", type:"short_answer", question:"简述 TCP 三次握手的过程。", answer:"SYN;SYN+ACK;ACK;连接请求;确认", score:10, explanation:"① 客户端 SYN；② 服务端 SYN+ACK；③ 客户端 ACK。", tags:["传输层","简答"] }
    ]}
  ]
};

/* ========== 7.5 学习数据层（与原生版共用字段与算法，见 docs/study-data-schema.md） ========== */
function defaultStudy(){
  return { studySchemaVersion:1, userQuestionStates:{}, collections:[], collectionItems:{}, reviewStates:{}, reviewEvents:[], dailyPlan:defaultDailyPlan(), dailyRecords:{}, recentSearches:[] };
}
function defaultDailyPlan(){
  return { id:"default", dailyQuestionTarget:30, dailyMinuteTarget:20, newQuestionLimit:15, reviewLimit:50, enabled:true, weekdays:[1,2,3,4,5,6,7], examDate:"", updatedAt:isoNow() };
}
function isoNow(ts){ return new Date(ts === undefined ? Date.now() : ts).toISOString(); }
function localDayKey(ts){
  const d = new Date(ts === undefined ? Date.now() : ts);
  return d.getFullYear() + "-" + pad2(d.getMonth()+1) + "-" + pad2(d.getDate());
}
function isoWeekday(ts){
  const w = new Date(ts === undefined ? Date.now() : ts).getDay();
  return w === 0 ? 7 : w;
}
function parseQRef(ref){
  const s = String(ref || ""); const i = s.indexOf(":");
  if(i <= 0 || i >= s.length - 1) return null;
  return { paperId:s.slice(0,i), questionId:s.slice(i+1) };
}
function qref(paperId, qid){ return String(paperId || "") + ":" + String(qid || ""); }
function stripMarkup(s){
  return String(s ?? "").replace(/<[^>]*>/g, " ").replace(/&nbsp;/gi, " ")
    .replace(/&amp;/gi, "&").replace(/&lt;/gi, "<").replace(/&gt;/gi, ">")
    .replace(/\s+/g, " ").trim();
}
function normalizeStudy(st){
  const out = defaultStudy();
  if(st && typeof st === "object" && !Array.isArray(st)){
    if(st.studySchemaVersion) out.studySchemaVersion = st.studySchemaVersion;
    if(st.userQuestionStates && typeof st.userQuestionStates === "object" && !Array.isArray(st.userQuestionStates)) out.userQuestionStates = st.userQuestionStates;
    if(Array.isArray(st.collections)) out.collections = st.collections;
    if(st.collectionItems && typeof st.collectionItems === "object" && !Array.isArray(st.collectionItems)) out.collectionItems = st.collectionItems;
    if(st.reviewStates && typeof st.reviewStates === "object" && !Array.isArray(st.reviewStates)) out.reviewStates = st.reviewStates;
    if(Array.isArray(st.reviewEvents)) out.reviewEvents = st.reviewEvents;
    if(st.dailyPlan && typeof st.dailyPlan === "object") out.dailyPlan = Object.assign(defaultDailyPlan(), st.dailyPlan);
    if(st.dailyRecords && typeof st.dailyRecords === "object" && !Array.isArray(st.dailyRecords)) out.dailyRecords = st.dailyRecords;
    if(Array.isArray(st.recentSearches)) out.recentSearches = st.recentSearches.slice(0,10);
  }
  Object.keys(out.userQuestionStates).forEach(k => {
    const s = out.userQuestionStates[k];
    if(!s || typeof s !== "object"){ delete out.userQuestionStates[k]; return }
    s.id = s.id || k;
    const p = parseQRef(s.id);
    if(p){ s.paperId = s.paperId || p.paperId; s.questionId = s.questionId || p.questionId }
    s.isFavorite = !!s.isFavorite;
    s.difficulty = ["easy","medium","hard"].includes(s.difficulty) ? s.difficulty : "";
    s.note = String(s.note || "");
  });
  out.collections = out.collections.filter(c => c && c.id).map(c => Object.assign({ id:"", name:"未命名专题", description:"", color:"orange", sortOrder:0, createdAt:isoNow(), updatedAt:isoNow(), deletedAt:null }, c));
  if(out.collections.length === 0){
    const t = isoNow();
    out.collections = [
      { id:"col-default-1", name:"考试重点", description:"考前必须复习的题目", color:"orange", sortOrder:0, createdAt:t, updatedAt:t, deletedAt:null },
      { id:"col-default-2", name:"易错题", description:"反复做错、容易混淆的题目", color:"red", sortOrder:1, createdAt:t, updatedAt:t, deletedAt:null },
      { id:"col-default-3", name:"必须记住", description:"需要背下来的公式与结论", color:"blue", sortOrder:2, createdAt:t, updatedAt:t, deletedAt:null }
    ];
  }
  Object.keys(out.collectionItems).forEach(k => {
    const it = out.collectionItems[k];
    if(!it || typeof it !== "object"){ delete out.collectionItems[k]; return }
    it.id = it.id || k;
    if(!it.collectionId && String(k).includes("|")) it.collectionId = String(k).split("|")[0];
    if(!it.questionRef && String(k).includes("|")) it.questionRef = String(k).split("|").slice(1).join("|");
  });
  Object.keys(out.reviewStates).forEach(k => {
    const rs = out.reviewStates[k];
    if(!rs || typeof rs !== "object"){ delete out.reviewStates[k]; return }
    rs.questionRef = rs.questionRef || k;
  });
  out.reviewEvents = out.reviewEvents.filter(e => e && e.id && e.questionRef);
  out.dailyPlan.weekdays = Array.isArray(out.dailyPlan.weekdays) && out.dailyPlan.weekdays.length ? out.dailyPlan.weekdays.filter(d => d >= 1 && d <= 7) : [1,2,3,4,5,6,7];
  return out;
}
const STUDY_D = ["", "easy", "medium", "hard"];
function difficultyLabel(d){ return ({easy:"简单", medium:"中等", hard:"困难"})[d] || "未设置" }
function uqState(ref){
  const s = DB.study.userQuestionStates[ref];
  if(s) return s;
  const p = parseQRef(ref) || { paperId:"", questionId:"" };
  return { id:ref, paperId:p.paperId, questionId:p.questionId, isFavorite:false, difficulty:"", note:"", createdAt:"", updatedAt:"" };
}
function uqEmpty(s){ return !s.isFavorite && !s.difficulty && !String(s.note || "").trim() }
function mutateUQ(ref, fn){
  const s = Object.assign({}, uqState(ref));
  fn(s);
  const p = parseQRef(ref) || { paperId:"", questionId:"" };
  s.id = ref; s.paperId = s.paperId || p.paperId; s.questionId = s.questionId || p.questionId;
  s.updatedAt = isoNow(); if(!s.createdAt) s.createdAt = s.updatedAt;
  if(uqEmpty(s)) delete DB.study.userQuestionStates[ref];
  else DB.study.userQuestionStates[ref] = s;
  saveDB();
}
function isFavWeb(ref){ const s = DB.study.userQuestionStates[ref]; return !!(s && s.isFavorite) }
function noteWeb(ref){ const s = DB.study.userQuestionStates[ref]; return (s && s.note) || "" }
function difficultyWeb(ref){ const s = DB.study.userQuestionStates[ref]; return (s && s.difficulty) || "" }
function toggleFavWeb(ref){ mutateUQ(ref, s => { s.isFavorite = !s.isFavorite }); return isFavWeb(ref) }
function setNoteWeb(ref, note){ mutateUQ(ref, s => { s.note = String(note || "") }) }
function setDifficultyWeb(ref, d){ mutateUQ(ref, s => { s.difficulty = STUDY_D.includes(d) ? d : "" }) }

/* 专题夹 */
function activeCollections(){ return DB.study.collections.filter(c => !c.deletedAt).sort((a,b) => (a.sortOrder||0)-(b.sortOrder||0) || String(a.createdAt).localeCompare(String(b.createdAt))) }
function collectionRefs(id){ return Object.values(DB.study.collectionItems).filter(it => it && it.collectionId === id && !it.deletedAt).map(it => it.questionRef) }
function collectionsContaining(ref){ const ids = new Set(Object.values(DB.study.collectionItems).filter(it => it && it.questionRef === ref && !it.deletedAt).map(it => it.collectionId)); return activeCollections().filter(c => ids.has(c.id)) }
function createCollection(name, desc, color){
  const n = String(name || "").trim(); if(!n) return null;
  const t = isoNow(); const order = Math.max(-1, ...DB.study.collections.map(c => +c.sortOrder || 0)) + 1;
  const c = { id: uid("col"), name:n, description:String(desc || ""), color: color || "orange", sortOrder:order, createdAt:t, updatedAt:t, deletedAt:null };
  DB.study.collections.push(c); saveDB(true); return c;
}
function updateCollection(id, name, desc, color){
  const c = DB.study.collections.find(x => x.id === id); if(!c) return;
  if(String(name || "").trim()) c.name = String(name).trim();
  c.description = String(desc || ""); c.color = color || c.color; c.updatedAt = isoNow(); saveDB(true);
}
function deleteCollection(id){
  const c = DB.study.collections.find(x => x.id === id); if(!c || c.deletedAt) return;
  const t = isoNow(); c.deletedAt = t; c.updatedAt = t;
  Object.values(DB.study.collectionItems).forEach(it => { if(it && it.collectionId === id && !it.deletedAt){ it.deletedAt = t; it.updatedAt = t } });
  saveDB(true);
}
function addToCollection(ref, id){
  if(!activeCollections().some(c => c.id === id)) return;
  const key = id + "|" + ref; const t = isoNow();
  const it = DB.study.collectionItems[key];
  if(it){ if(it.deletedAt){ it.deletedAt = null; it.updatedAt = t } }
  else DB.study.collectionItems[key] = { id:key, collectionId:id, questionRef:ref, addedAt:t, updatedAt:t, deletedAt:null };
  saveDB();
}
function removeFromCollection(ref, id){
  const key = id + "|" + ref; const it = DB.study.collectionItems[key];
  if(!it || it.deletedAt) return;
  const t = isoNow(); it.deletedAt = t; it.updatedAt = t; saveDB();
}
function toggleCollection(ref, id){ if(DB.study.collectionItems[id + "|" + ref] && !DB.study.collectionItems[id + "|" + ref].deletedAt) removeFromCollection(ref, id); else addToCollection(ref, id) }

/* 间隔复习算法（algorithmVersion = 1，必须与原生 ReviewScheduler 完全一致） */
const REVIEW_ALGO = { version:1, minEase:1.3, maxEase:3.2, maxStage:7, againDelaySec:600, newEase:2.5 };
const REVIEW_RATINGS = ["again","hard","good","easy"];
function reviewRatingLabel(r){ return ({again:"忘记", hard:"困难", good:"一般", easy:"简单"})[r] || r }
function freshReviewState(ref, dueNow){
  return { questionRef:ref, stage:0, repetitions:0, intervalDays:0, easeFactor:2.5, lastReviewedAt:"", nextReviewAt: dueNow === false ? "" : isoNow(), lastRating:"", lapseCount:0, updatedAt:isoNow(), algorithmVersion:1 };
}
function scheduleReview(cur, rating, ts, answerCorrect){
  const base = cur || { questionRef:"", stage:0, repetitions:0, intervalDays:0, easeFactor:2.5, lapseCount:0, lastReviewedAt:"", nextReviewAt:"", lastRating:"", updatedAt:isoNow(), algorithmVersion:1 };
  const prevInterval = +base.intervalDays || 0, prevStage = +base.stage || 0, prevEase = +base.easeFactor || 2.5;
  let stage = prevStage, reps = +base.repetitions || 0, interval = prevInterval, ease = prevEase, lapse = +base.lapseCount || 0;
  const reviewedAt = new Date(ts === undefined ? Date.now() : ts);
  let nextDate;
  if(rating === "again"){
    stage = 0; reps = 0; interval = 0; ease = Math.max(1.3, ease - 0.2); lapse += 1;
    nextDate = new Date(reviewedAt.getTime() + 600000);
  } else if(rating === "hard"){
    stage = Math.min(7, Math.max(1, stage)); reps += 1; ease = Math.max(1.3, ease - 0.15);
    interval = prevInterval <= 0 ? 1 : Math.max(1, Math.round(prevInterval * 1.2));
    nextDate = new Date(reviewedAt.getTime() + interval * 86400000);
  } else if(rating === "good"){
    stage = Math.min(7, stage + 1); reps += 1;
    interval = prevInterval <= 0 ? 1 : Math.max(prevInterval + 1, Math.round(prevInterval * ease));
    nextDate = new Date(reviewedAt.getTime() + interval * 86400000);
  } else {
    stage = Math.min(7, stage + 2); reps += 1; ease = Math.min(3.2, ease + 0.15);
    interval = prevInterval <= 0 ? 3 : Math.max(prevInterval + 2, Math.round(prevInterval * ease * 1.3));
    nextDate = new Date(reviewedAt.getTime() + interval * 86400000);
  }
  const at = reviewedAt.toISOString();
  return {
    state: { questionRef:base.questionRef || "", stage, repetitions:reps, intervalDays:interval, easeFactor:ease, lastReviewedAt:at, nextReviewAt:nextDate.toISOString(), lastRating:rating, lapseCount:lapse, updatedAt:at, algorithmVersion:1 },
    event: { id:uid("rev"), questionRef:base.questionRef || "", rating, reviewedAt:at, prevIntervalDays:prevInterval, newIntervalDays:interval, prevStage, newStage:stage, prevEase, newEase:ease, answerCorrect: answerCorrect === undefined ? null : answerCorrect, algorithmVersion:1 }
  };
}
function replayReviewEvents(events){
  const sorted = (events || []).slice().sort((a,b) => {
    const ta = Date.parse(a.reviewedAt) || 0, tb = Date.parse(b.reviewedAt) || 0;
    return ta !== tb ? ta - tb : String(a.id).localeCompare(String(b.id));
  });
  let st = null;
  sorted.forEach(e => {
    if(!REVIEW_RATINGS.includes(e.rating)) return;
    const cur = st || { questionRef:e.questionRef, stage:0, repetitions:0, intervalDays:0, easeFactor:2.5, lapseCount:0, lastReviewedAt:"", nextReviewAt:"", lastRating:"", updatedAt:isoNow(), algorithmVersion:1 };
    cur.questionRef = e.questionRef;
    st = scheduleReview(cur, e.rating, Date.parse(e.reviewedAt) || Date.now(), e.answerCorrect === undefined ? null : e.answerCorrect).state;
  });
  return st;
}
function isReviewDue(st, ts){ if(!st) return false; if(!st.nextReviewAt) return true; const t = Date.parse(st.nextReviewAt); return isNaN(t) ? true : t <= (ts === undefined ? Date.now() : ts) }
function isReviewOverdue(st, ts){
  if(!st || !st.nextReviewAt) return false;
  const now = ts === undefined ? Date.now() : ts;
  const t = Date.parse(st.nextReviewAt); if(isNaN(t)) return false;
  return localDayKey(t) < localDayKey(now) && t < now;
}
function addToReviewWeb(ref){
  if(!DB.study.reviewStates[ref]){ DB.study.reviewStates[ref] = freshReviewState(ref, true); saveDB(); return true }
  return false;
}
function removeFromReviewWeb(ref){
  delete DB.study.reviewStates[ref];
  DB.study.reviewEvents = DB.study.reviewEvents.filter(e => e.questionRef !== ref);
  saveDB();
}
function reviewQuestionWeb(ref, rating, answerCorrect){
  const cur = DB.study.reviewStates[ref] || freshReviewState(ref, true);
  const out = scheduleReview(Object.assign({}, cur, { questionRef:ref }), rating, Date.now(), answerCorrect);
  out.state.questionRef = ref; out.event.questionRef = ref;
  DB.study.reviewStates[ref] = out.state;
  DB.study.reviewEvents.push(out.event);
  if(DB.study.reviewEvents.length > 10000) DB.study.reviewEvents = DB.study.reviewEvents.slice(-10000);
  recordDailyReviewWeb(ref);
  saveDB();
  return out.state;
}

/* 每日学习计划与记录 */
function todayRecordWeb(dateKey){
  const k = dateKey || localDayKey();
  let r = DB.study.dailyRecords[k];
  if(!r){ r = { date:k, reviewedCount:0, newQuestionCount:0, practiceCount:0, uniqueQuestionCount:0, answerCount:0, usedSeconds:0, completed:false, completedAt:"", updatedAt:isoNow(), refs:[], reviewRefs:[] }; DB.study.dailyRecords[k] = r }
  if(!Array.isArray(r.refs)) r.refs = [];
  if(!Array.isArray(r.reviewRefs)) r.reviewRefs = [];
  return r;
}
function refreshDailyCompletionWeb(r){
  const plan = DB.study.dailyPlan || defaultDailyPlan();
  const done = Math.max(+r.uniqueQuestionCount || 0, +r.reviewedCount || 0);
  const was = !!r.completed;
  r.completed = done >= Math.max(1, +plan.dailyQuestionTarget || 30);
  if(r.completed && !was) r.completedAt = isoNow();
  if(!r.completed) r.completedAt = "";
}
function recordDailyPracticeWeb(refs, usedSec){
  if(!refs || !refs.length) return;
  const rec = todayRecordWeb();
  const doneBefore = new Set();
  (DB.records || []).forEach(r => {
    if(r.source && Array.isArray(r.source.questionRefs)) r.source.questionRefs.forEach(x => doneBefore.add(x));
    else (r.items || []).forEach(it => doneBefore.add(qref(r.paperId || "", (it.q && it.q.id) || "")));
  });
  rec.newQuestionCount = (+rec.newQuestionCount || 0) + Array.from(new Set(refs)).filter(x => !doneBefore.has(x)).length;
  rec.refs = Array.from(new Set(rec.refs.concat(refs))).sort();
  rec.uniqueQuestionCount = Math.max(+rec.uniqueQuestionCount || 0, rec.refs.length);
  rec.answerCount = (+rec.answerCount || 0) + refs.length;
  rec.practiceCount = (+rec.practiceCount || 0) + 1;
  rec.usedSeconds = (+rec.usedSeconds || 0) + Math.max(0, usedSec || 0);
  rec.updatedAt = isoNow(); refreshDailyCompletionWeb(rec);
}
function recordDailyReviewWeb(ref){
  const rec = todayRecordWeb();
  if(!rec.reviewRefs.includes(ref)){ rec.reviewRefs.push(ref); rec.reviewRefs.sort() }
  rec.reviewedCount = rec.reviewRefs.length;
  if(!rec.refs.includes(ref)){ rec.refs.push(ref); rec.refs.sort() }
  rec.uniqueQuestionCount = Math.max(+rec.uniqueQuestionCount || 0, rec.refs.length);
  rec.updatedAt = isoNow(); refreshDailyCompletionWeb(rec);
}
function dailySnapshotWeb(ts){
  const now = ts === undefined ? Date.now() : ts;
  const plan = DB.study.dailyPlan || defaultDailyPlan();
  const merges = DB.questionMerges || {};
  const existing = new Set(); const order = [];
  DB.papers.forEach(p => (p.questions || []).forEach(q => { const ref = qref(p.id, q.id || ""); existing.add(ref); order.push(ref) }));
  const dueList = [];
  Object.keys(DB.study.reviewStates).forEach(ref => {
    const st = DB.study.reviewStates[ref];
    if(existing.has(ref) && isReviewDue(st, now)) dueList.push({ ref, overdue:isReviewOverdue(st, now), next:Date.parse(st.nextReviewAt) || 0 });
  });
  dueList.sort((a,b) => (a.overdue !== b.overdue) ? (a.overdue ? -1 : 1) : (a.next - b.next || a.ref.localeCompare(b.ref)));
  const overdueRefs = dueList.filter(d => d.overdue).map(d => d.ref);
  const dueAll = dueList.map(d => d.ref);
  const doneRefs = new Set();
  (DB.records || []).forEach(r => {
    if(r.source && Array.isArray(r.source.questionRefs)) r.source.questionRefs.forEach(x => doneRefs.add(resolveRefWeb(x, merges)));
    else (r.items || []).forEach(it => doneRefs.add(resolveRefWeb(qref(r.paperId || "", (it.q && it.q.id) || ""), merges)));
  });
  const sortedWrong = DB.wrong.filter(w => !w.mastered).slice().sort((a,b) => (b.wrongCount||1)-(a.wrongCount||1) || String(b.lastAt||"").localeCompare(String(a.lastAt||"")));
  const activeExam = (typeof activeExamPlanWeb === "function") ? activeExamPlanWeb(now) : null;
  const links = (typeof resolvedKnowledgeLinksWeb === "function") ? resolvedKnowledgeLinksWeb() : {};
  let dueRefs = [], newRefs = [], weakRefs = [];
  let phaseCode = "", phaseLabel = "", phaseDaysLeft = null;
  if(activeExam){
    const dl = examDaysLeftForWeb(activeExam.examAt, now) ?? 0;
    const ph = examPhaseWeb(dl);
    phaseCode = ph.code; phaseLabel = ph.label; phaseDaysLeft = dl;
    const st = activeExam.strategy || {};
    const sum = (+st.reviewRatio||0) + (+st.weakRatio||0) + (+st.newRatio||0);
    const ratios = sum > 0.000001 ? { reviewRatio:(+st.reviewRatio||0)/sum, weakRatio:(+st.weakRatio||0)/sum, newRatio:(+st.newRatio||0)/sum } : ph.strategy;
    const timeBudget = Math.max(1, Math.floor(Math.max(5, +activeExam.dailyMinutes || 60) / 2));
    const totalTarget = Math.min(Math.max(1, +plan.dailyQuestionTarget || 30), timeBudget);
    const reviewLimit = Math.max(1, +plan.reviewLimit || 50);
    const newLimit = Math.max(0, +plan.newQuestionLimit || 15);
    const scopeIds = new Set(activeExam.knowledgePointIds || []);
    const inScope = ref => scopeIds.size === 0 || ((links[ref] || []).some(id => scopeIds.has(id)));
    const newAll = order.filter(ref => !doneRefs.has(ref) && !DB.study.reviewStates[ref] && inScope(ref));
    const weakAll = [];
    for(const w of sortedWrong){
      const ref = resolveRefWeb(qref(w.paperId || "", (w.question && w.question.id) || ""), merges);
      if(existing.has(ref) && inScope(ref) && !weakAll.includes(ref)) weakAll.push(ref);
    }
    const dueCap = Math.min(reviewLimit, totalTarget);
    let dueWant = Math.round(totalTarget * ratios.reviewRatio);
    if(ratios.reviewRatio > 0 && dueWant < 1) dueWant = 1;
    dueRefs = dueAll.slice(0, Math.min(dueCap, dueWant));
    const remainAfterDue = Math.max(0, totalTarget - dueRefs.length);
    let weakWant = Math.round(totalTarget * ratios.weakRatio);
    if(ratios.weakRatio > 0 && weakWant < 1) weakWant = 1;
    const weakPool = weakAll.filter(r => !dueRefs.includes(r));
    weakRefs = weakPool.slice(0, Math.min(remainAfterDue, weakWant));
    const remainAfterWeak = Math.max(0, totalTarget - dueRefs.length - weakRefs.length);
    let newWant = Math.round(totalTarget * ratios.newRatio);
    if(ratios.newRatio > 0 && newWant < 1) newWant = 1;
    const newPool = newAll.filter(r => !dueRefs.includes(r) && !weakRefs.includes(r));
    newRefs = newPool.slice(0, Math.min(remainAfterWeak, Math.min(newLimit, newWant)));
    let left = totalTarget - dueRefs.length - weakRefs.length - newRefs.length;
    if(left > 0){
      for(const r of dueAll){ if(left <= 0 || dueRefs.length >= dueCap) break; if(!dueRefs.includes(r)){ dueRefs.push(r); left--; } }
    }
    if(left > 0){
      for(const r of weakPool){ if(left <= 0) break; if(!weakRefs.includes(r)){ weakRefs.push(r); left--; } }
    }
    if(left > 0 && newRefs.length < newLimit){
      for(const r of newPool){ if(left <= 0 || newRefs.length >= newLimit) break; if(!newRefs.includes(r)){ newRefs.push(r); left--; } }
    }
  } else {
    dueRefs = dueAll.slice(0, Math.max(1, +plan.reviewLimit || 50));
    const remaining = Math.max(0, (+plan.dailyQuestionTarget || 30) - dueRefs.length);
    if((+plan.newQuestionLimit || 0) > 0 && remaining > 0){
      for(const ref of order){
        if(doneRefs.has(ref) || DB.study.reviewStates[ref]) continue;
        newRefs.push(ref);
        if(newRefs.length >= Math.min(+plan.newQuestionLimit || 0, remaining)) break;
      }
    }
    const blocked = new Set(dueRefs);
    const remainAfterNew = Math.max(0, remaining - newRefs.length);
    if(remainAfterNew > 0){
      for(const w of sortedWrong){
        const qid = (w.question && w.question.id) || "";
        const ref = resolveRefWeb(qref(w.paperId || "", qid), merges);
        if(!existing.has(ref) || blocked.has(ref) || newRefs.includes(ref) || weakRefs.includes(ref)) continue;
        weakRefs.push(ref);
        if(weakRefs.length >= remainAfterNew) break;
      }
    }
  }
  const rec = DB.study.dailyRecords[localDayKey(now)] || { date:localDayKey(now), reviewedCount:0, newQuestionCount:0, practiceCount:0, uniqueQuestionCount:0, answerCount:0, usedSeconds:0, completed:false, completedAt:"", updatedAt:isoNow(), refs:[], reviewRefs:[] };
  let streak = 0;
  for(let offset=0; offset<366; offset++){
    const d = new Date(now); d.setDate(d.getDate() - offset);
    const r = DB.study.dailyRecords[localDayKey(d.getTime())];
    const active = r && ((r.answerCount||0) > 0 || (r.reviewedCount||0) > 0 || (r.practiceCount||0) > 0);
    if(active) streak++;
    else if(offset === 0) continue;
    else break;
  }
  let examDaysLeft = null;
  if(activeExam){
    examDaysLeft = phaseDaysLeft;
  } else if(plan.examDate){
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(plan.examDate);
    if(m){
      const today = new Date(now); today.setHours(0,0,0,0);
      const exam = new Date(+m[1], +m[2]-1, +m[3], 0, 0, 0, 0);
      examDaysLeft = Math.round((exam.getTime() - today.getTime()) / 86400000);
    }
  }
  const totalCount = dueRefs.length + newRefs.length + weakRefs.length;
  return { date:localDayKey(now), dueRefs, overdueRefs, newRefs, weakRefs, target:+plan.dailyQuestionTarget||30,
    record:rec, streakDays:streak, examDaysLeft,
    isStudyDay: !!plan.enabled && plan.weekdays.includes(isoWeekday(now)),
    examDate: activeExam ? String(activeExam.examAt || "").slice(0,10) : (plan.examDate||""),
    examPlanId: activeExam ? activeExam.id : "", examPlanName: activeExam ? activeExam.name : "",
    examPhase: phaseCode, examPhaseLabel: phaseLabel,
    examTargetScore: activeExam ? (+activeExam.targetScore || 0) : 0,
    estimatedMinutes: activeExam ? totalCount * 2 : 0,
    examPlan: activeExam || null };
}

/* 搜索索引与筛选（字段语义与原生 StudySearch 一致） */
function searchItemsWeb(){
  const st = DB.study;
  const wrongByRef = {};
  (DB.wrong || []).forEach(w => { const qid = (w.question && w.question.id) || ""; const ref = qref(w.paperId || "", qid); if(!wrongByRef[ref]) wrongByRef[ref] = w });
  const colNames = {}; activeCollections().forEach(c => { colNames[c.id] = c.name });
  const memberships = {};
  Object.values(st.collectionItems || {}).forEach(it => { if(it && !it.deletedAt && colNames[it.collectionId]) (memberships[it.questionRef] = memberships[it.questionRef] || []).push(it.collectionId) });
  const stats = {};
  (DB.records || []).forEach(rec => {
    const refs = rec.source && Array.isArray(rec.source.questionRefs) ? rec.source.questionRefs : null;
    (rec.items || []).forEach((it, i) => {
      const ref = refs && i < refs.length ? refs[i] : qref(rec.paperId || "", (it.q && it.q.id) || "");
      const s = stats[ref] || (stats[ref] = { times:0, correct:0, lastCorrect:null, lastAt:"" });
      s.times++;
      if(it.r && it.r.correct === true) s.correct++;
      s.lastCorrect = it.r ? it.r.correct : null;
      s.lastAt = rec.endTime || rec.endAt || "";
    });
  });
  const out = [];
  (DB.papers || []).forEach(p => (p.questions || []).forEach(q => {
    const ref = qref(p.id, q.id || "");
    const us = st.userQuestionStates[ref] || null;
    const w = wrongByRef[ref] || null;
    const sm = stats[ref] || null;
    const cols = (memberships[ref] || []).slice().sort();
    const item = {
      ref, paperId:p.id, paperTitle:p.title || "", subject:p.subject || "", question:q,
      isFavorite: !!(us && us.isFavorite), difficulty:(us && us.difficulty) || "", note:(us && us.note) || "",
      collectionIds:cols, collectionNames:cols.map(id => colNames[id]).filter(Boolean).sort(),
      hasWrong: !!w, wrongCount:(w && w.wrongCount) || 0, wrongMastered: !!(w && w.mastered),
      reviewState: st.reviewStates[ref] || null,
      timesDone: sm ? sm.times : 0, correctRate: sm && sm.times ? sm.correct / sm.times : 0,
      lastCorrect: sm ? sm.lastCorrect : null, lastDoneAt: sm ? sm.lastAt : ""
    };
    const tags = Array.isArray(q.tags) ? q.tags : [];
    item.searchText = [stripMarkup(q.question), stripMarkup(q.explanation), (q.options || []).join(" "), q.answer, tags.join(" "), p.title || "", p.subject || "", item.note, item.collectionNames.join(" "), tags.join(" ")].join("\n").toLowerCase();
    out.push(item);
  }));
  return out;
}
function searchMatchesWeb(it, q, ts){
  q = q || {};
  if(q.paperId && it.paperId !== q.paperId) return false;
  if(q.subject && it.subject !== q.subject) return false;
  if(q.types && q.types.length && !q.types.includes(it.question.type)) return false;
  if(q.tags && q.tags.length && !q.tags.some(t => (it.question.tags || []).includes(t))) return false;
  if(q.difficulty && q.difficulty.length){ const d = it.difficulty || "unset"; if(!q.difficulty.includes(d)) return false }
  if(q.favorite === "yes" && !it.isFavorite) return false;
  if(q.favorite === "no" && it.isFavorite) return false;
  if(q.wrongState === "wrong" && !it.hasWrong) return false;
  if(q.wrongState === "never" && it.hasWrong) return false;
  if(q.wrongState === "mastered" && !(it.hasWrong && it.wrongMastered)) return false;
  if(q.wrongState === "unmastered" && !(it.hasWrong && !it.wrongMastered)) return false;
  if(q.reviewState === "none" && it.reviewState) return false;
  if(q.reviewState === "due" && !isReviewDue(it.reviewState, ts)) return false;
  if(q.reviewState === "overdue" && !isReviewOverdue(it.reviewState, ts)) return false;
  if(q.reviewState === "mastered" && !(it.reviewState && (it.reviewState.stage >= 5 || it.reviewState.intervalDays >= 30))) return false;
  if(q.doneState === "undone" && it.timesDone !== 0) return false;
  if(q.doneState === "done" && it.timesDone === 0) return false;
  if(q.doneState === "correct" && it.lastCorrect !== true) return false;
  if(q.doneState === "wrong" && it.lastCorrect !== false) return false;
  if(q.accuracy){
    if(it.timesDone === 0) return false;
    if(q.accuracy === "high" && it.correctRate < 0.8) return false;
    if(q.accuracy === "mid" && (it.correctRate < 0.6 || it.correctRate >= 0.8)) return false;
    if(q.accuracy === "low" && it.correctRate >= 0.6) return false;
  }
  if(q.recent === "7d"){
    const t = Date.parse(it.lastDoneAt); if(isNaN(t) || t < (ts || Date.now()) - 7 * 86400000) return false;
  } else if(q.recent === "never" && it.timesDone !== 0) return false;
  const kw = String(q.keyword || "").trim().toLowerCase();
  if(kw){ const tokens = kw.split(/\s+/).filter(Boolean); for(const t of tokens) if(!it.searchText.includes(t)) return false }
  return true;
}
function searchFilterWeb(items, query, collectionRefsArr){
  const now = Date.now();
  let out = items.filter(it => {
    if(collectionRefsArr && !collectionRefsArr.includes(it.ref)) return false;
    return searchMatchesWeb(it, query || {}, now);
  });
  const sort = (query || {}).sort || "relevance";
  if(sort === "recent") out.sort((a,b) => (Date.parse(b.lastDoneAt)||0) - (Date.parse(a.lastDoneAt)||0));
  else if(sort === "wrong") out.sort((a,b) => (b.wrongCount - a.wrongCount) || (a.correctRate - b.correctRate));
  else if(sort === "accuracy") out.sort((a,b) => (a.timesDone > 0 ? a.correctRate : 2) - (b.timesDone > 0 ? b.correctRate : 2));
  return out;
}
function highlightKeyword(text, kw){
  const esc0 = esc(text);
  const k = String(kw || "").trim(); if(!k) return esc0;
  const tokens = k.split(/\s+/).filter(Boolean).map(t => t.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  return esc0.replace(new RegExp("(" + tokens.join("|") + ")", "gi"), "<mark>$1</mark>");
}

/* 统一练习组卷 */
function buildPracticeWeb(items, kind, filters, collectionId, title, limit, order, mode){
  const seen = new Set(); let list = [];
  (items || []).forEach(it => { if(it && !seen.has(it.ref)){ seen.add(it.ref); list.push(it) } });
  if(!list.length) return null;
  if(order === "random") list = shuffle(list);
  else if(order === "weak") list.sort((a,b) => {
    if(b.wrongCount !== a.wrongCount) return b.wrongCount - a.wrongCount;
    const ar = a.timesDone > 0 ? a.correctRate : 2, br = b.timesDone > 0 ? b.correctRate : 2;
    if(ar !== br) return ar - br;
    return b.timesDone - a.timesDone;
  });
  if(limit > 0 && list.length > limit) list = list.slice(0, limit);
  const refs = list.map(it => it.ref);
  const qs = list.map(it => {
    const q = Object.assign({}, it.question);
    q.id = it.ref; q._originPaperId = it.paperId; q._originQuestionId = it.question.id || "";
    if(!Array.isArray(q.tags)) q.tags = it.question.tags || [];
    return q;
  });
  const labels = { wrong:"错题重练", favorite:"收藏练习", collection:"专题练习", filtered:"专项练习", review:"今日复习", random:"随机练习" };
  const paper = { id:"tmp-" + uid("p"), title: title || ((labels[kind] || "练习") + "（" + qs.length + " 题）"), description:"临时练习卷，不写回题库", duration:Math.max(5, qs.length * 2), questions:qs };
  return { paper, mode:mode || "practice", source:{ kind:kind, filters:filters || {}, questionRefs:refs, collectionId:collectionId || "" } };
}
function refQuestionWeb(ref){
  const p = parseQRef(ref); if(!p) return null;
  const paper = findPaper(p.paperId); if(!paper) return null;
  const q = (paper.questions || []).find(x => String(x.id) === p.questionId); if(!q) return null;
  return { paper, question:q };
}
function addRecentSearchWeb(kw){
  if(cfg("studySearchHistory") === false) return;
  const k = String(kw || "").trim(); if(!k) return;
  const list = [k].concat((DB.study.recentSearches || []).filter(x => x !== k)).slice(0, 10);
  DB.study.recentSearches = list; saveDB();
}

/* ========== 7.6 学习功能路由（搜索 / 收藏 / 专题 / 复习 / 计划 / 专项组卷） ========== */
function startReviewWeb(refs, title){
  if(!refs || !refs.length){ toast("今天没有到期的复习", "warn"); return }
  go("reviewSession", { refs: JSON.stringify(refs), title: title || "今日复习" });
}
function startDailyNewWeb(){
  const snap = dailySnapshotWeb();
  const set = new Set(snap.newRefs.concat(snap.weakRefs));
  const items = searchItemsWeb().filter(it => set.has(it.ref));
  const built = buildPracticeWeb(items, "filtered", {}, "", "今日新题练习", 0, "original", "practice");
  if(!built){ toast("今天没有待安排的新题或薄弱题", "warn"); return }
  startQuiz({ paper:built.paper, questions:built.paper.questions, mode:built.mode, shuffleOptions:cfg("practice.shuffleOptions"),
    layout:cfg("practice.layout") || "all", title:built.paper.title, source:built.source });
}
function startRandomPracticeWeb(){
  const all = searchItemsWeb();
  if(!all.length){ toast("题库还是空的", "warn"); return }
  const built = buildPracticeWeb(all, "random", {}, "", "随机练习（20 题）", 20, "random", "practice");
  startQuiz({ paper:built.paper, questions:built.paper.questions, mode:"practice", shuffleOptions:cfg("practice.shuffleOptions"),
    layout:cfg("practice.layout") || "all", title:built.paper.title, source:built.source });
}
function startBuiltPracticeWeb(built){
  if(!built) return;
  startQuiz({ paper:built.paper, questions:built.paper.questions, mode:built.mode,
    durationSec: built.mode === "exam" ? (toNum(cfg("exam.duration"), 60) * 60) : 0,
    shuffleOptions:cfg(built.mode === "exam" ? "exam.shuffleOptions" : "practice.shuffleOptions"),
    layout:cfg(built.mode === "exam" ? "exam.layout" : "practice.layout") || (built.mode === "exam" ? "single" : "all"),
    title:built.paper.title, source:built.source });
}
const SQ = { keyword:"", paperId:"", subject:"", types:[], tags:[], difficulty:[], favorite:"", wrongState:"", reviewState:"", doneState:"", accuracy:"", recent:"", sort:"relevance", favOnly:false, showFilters:false };
function sqReset(){ Object.assign(SQ, { keyword:"", paperId:"", subject:"", types:[], tags:[], difficulty:[], favorite:"", wrongState:"", reviewState:"", doneState:"", accuracy:"", recent:"", sort:"relevance", favOnly:false, showFilters:false }) }
function sqPracticeFilter(){
  return { paperIds:SQ.paperId?[SQ.paperId]:[], subjects:SQ.subject?[SQ.subject]:[], types:SQ.types.slice(), tags:SQ.tags.slice(),
    difficulty:SQ.difficulty.slice(), favorite:SQ.favorite === "yes" ? "favorite" : (SQ.favorite === "no" ? "notFavorite" : ""),
    wrongState:SQ.wrongState, reviewState:SQ.reviewState, doneState:SQ.doneState, keyword:SQ.keyword };
}
function practiceFiltersWeb(q){
  q = q || {};
  return { paperIds: q.paperId ? [q.paperId] : [], subjects: q.subject ? [q.subject] : [],
    types: (q.types || []).slice(), tags: (q.tags || []).slice(), difficulty: (q.difficulty || []).slice(),
    favorite: q.favorite === "yes" ? "favorite" : (q.favorite === "no" ? "notFavorite" : (q.favorite || "")),
    wrongState: q.wrongState || "", reviewState: q.reviewState || "", doneState: q.doneState || "",
    keyword: q.keyword || "" };
}
function sqHasFilters(){
  return !!(SQ.paperId || SQ.subject || SQ.types.length || SQ.tags.length || SQ.difficulty.length || SQ.favorite || SQ.wrongState || SQ.reviewState || SQ.doneState || SQ.accuracy || SQ.recent);
}

ROUTES.search = function(params){
  const wantFav = params.fav === "1";
  if(wantFav !== SQ.favOnly){ sqReset(); SQ.favOnly = wantFav; if(wantFav) SQ.favorite = "yes" }
  else if(wantFav) SQ.favorite = "yes";
  const all = searchItemsWeb();
  const items = searchFilterWeb(all, SQ, null);
  const subjects = uniq(DB.papers.map(p => p.subject || "").filter(Boolean)).sort();
  const papers = DB.papers.map(p => ({ id:p.id, title:p.title || "" }));
  const tags = allTags();
  const activeFilters = sqHasFilters();
  let html = '<div class="card pad" style="margin-bottom:.9rem">' +
    '<div class="row" style="gap:.4rem"><input class="input" id="sq-kw" aria-label="搜索题库" placeholder="搜索题干 / 选项 / 答案 / 解析 / 标签 / 试卷 / 笔记" value="' + esc(SQ.keyword) + '" style="flex:1">' +
    '<button class="btn p s" id="sq-go">搜索</button></div>' +
    '<div class="filters" style="margin-top:.6rem">' +
      (SQ.favOnly ? '' : '<span class="chip' + (SQ.favorite === "yes" ? ' on' : '') + '" data-qf="favorite:yes">★ 已收藏</span>') +
      '<span class="chip' + (SQ.doneState === "undone" ? ' on' : '') + '" data-qf="doneState:undone">未做过</span>' +
      '<span class="chip' + (SQ.reviewState === "due" ? ' on' : '') + '" data-qf="reviewState:due">待复习</span>' +
      '<span class="chip' + (SQ.wrongState === "unmastered" ? ' on' : '') + '" data-qf="wrongState:unmastered">未掌握</span>' +
      '<span class="chip' + (SQ.difficulty.includes("hard") ? ' on' : '') + '" data-qf="difficulty:hard">困难</span>' +
      '<button class="btn s g" id="sq-filter">⚙️ 高级筛选' + (activeFilters ? " ●" : "") + '</button>' +
      (activeFilters ? '<button class="btn s g" id="sq-clear">清空筛选</button>' : '') +
    '</div>';
  if(SQ.showFilters){
    html += '<div style="margin-top:.7rem;border-top:1px solid var(--line);padding-top:.7rem">' +
      '<div class="field"><label class="label">科目</label><div class="filters">' +
        '<span class="chip' + (!SQ.subject ? ' on' : '') + '" data-qf="subject:">全部</span>' +
        subjects.map(s => '<span class="chip' + (SQ.subject === s ? ' on' : '') + '" data-qf="subject:' + esc(s) + '">' + esc(s) + '</span>').join("") +
      '</div></div>' +
      '<div class="grid g2"><div class="field"><label class="label">试卷</label><select class="input" id="sq-paper"><option value="">全部试卷</option>' +
        papers.map(p => '<option value="' + esc(p.id) + '"' + (SQ.paperId === p.id ? ' selected' : '') + '>' + esc(p.title) + '</option>').join("") + '</select></div>' +
      '<div class="field"><label class="label">排序</label><select class="input" id="sq-sort">' +
        [["relevance","默认相关"],["recent","最近做过"],["wrong","错得最多"],["accuracy","正确率最低"]].map(o => '<option value="' + o[0] + '"' + (SQ.sort === o[0] ? ' selected' : '') + '>' + o[1] + '</option>').join("") + '</select></div></div>' +
      '<div class="field"><label class="label">题型（可多选）</label><div class="filters">' +
        TYPE_ORDER.map(t => '<span class="chip' + (SQ.types.includes(t) ? ' on' : '') + '" data-qm="types:' + t + '">' + typeName(t) + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">个人难度</label><div class="filters">' +
        [["easy","简单"],["medium","中等"],["hard","困难"],["unset","未设置"]].map(o => '<span class="chip' + (SQ.difficulty.includes(o[0]) ? ' on' : '') + '" data-qm="difficulty:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      (tags.length ? '<div class="field"><label class="label">标签（命中任一）</label><div class="filters">' +
        tags.map(t => '<span class="chip' + (SQ.tags.includes(t) ? ' on' : '') + '" data-qm="tags:' + esc(t) + '">' + esc(t) + '</span>').join("") + '</div></div>' : '') +
      '<div class="field"><label class="label">收藏</label><div class="filters">' +
        [["","全部"],["yes","已收藏"],["no","未收藏"]].map(o => '<span class="chip' + (SQ.favorite === o[0] ? ' on' : '') + '" data-qs="favorite:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">错题状态</label><div class="filters">' +
        [["","全部"],["wrong","错过"],["never","未错过"],["mastered","已掌握"],["unmastered","未掌握"]].map(o => '<span class="chip' + (SQ.wrongState === o[0] ? ' on' : '') + '" data-qs="wrongState:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">复习状态</label><div class="filters">' +
        [["","全部"],["none","未加入"],["due","待复习"],["overdue","已逾期"],["mastered","已掌握"]].map(o => '<span class="chip' + (SQ.reviewState === o[0] ? ' on' : '') + '" data-qs="reviewState:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">做题状态</label><div class="filters">' +
        [["","全部"],["undone","未做过"],["done","做过"],["correct","做对"],["wrong","做错"]].map(o => '<span class="chip' + (SQ.doneState === o[0] ? ' on' : '') + '" data-qs="doneState:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">正确率</label><div class="filters">' +
        [["","全部"],["high","80% 以上"],["mid","60%–79%"],["low","60% 以下"]].map(o => '<span class="chip' + (SQ.accuracy === o[0] ? ' on' : '') + '" data-qs="accuracy:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">时间</label><div class="filters">' +
        [["","全部"],["7d","最近 7 天做过"],["never","从未做过"]].map(o => '<span class="chip' + (SQ.recent === o[0] ? ' on' : '') + '" data-qs="recent:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
    '</div>';
  }
  html += '</div>';
  if(!SQ.keyword && !SQ.favOnly && (DB.study.recentSearches || []).length){
    html += '<div class="card pad" style="margin-bottom:.9rem"><div class="between"><span class="muted small">最近搜索</span><button class="btn s g" id="sq-clear-recent">清除</button></div>' +
      '<div class="filters" style="margin-top:.5rem">' + DB.study.recentSearches.map(t => '<span class="chip" data-recent="' + esc(t) + '">' + esc(t) + '</span>').join("") + '</div></div>';
  }
  html += '<div class="between" style="margin-bottom:.6rem"><span class="muted small">共 ' + items.length + ' 道题' + (SQ.favOnly ? ' · 收藏夹' : '') + '</span>' +
    '<span class="row" style="gap:.4rem"><button class="btn p s" id="sq-practice"' + (items.length ? '' : ' disabled') + '>▶ 开始练习</button>' +
    '<button class="btn s" id="sq-exam"' + (items.length ? '' : ' disabled') + '>📝 考试</button></span></div>';
  html += '<div id="sq-list">' + items.map(it => {
    const stem = stripMarkup(it.question.question);
    return '<div class="card pad" style="margin-bottom:.6rem" data-sref="' + esc(it.ref) + '">' +
      '<div class="between" style="align-items:flex-start;gap:.5rem"><div style="flex:1;min-width:0">' +
        '<div class="li-t clamp2" style="font-weight:600">' + highlightKeyword(stem.length > 140 ? stem.slice(0,140)+'…' : stem, SQ.keyword) + '</div>' +
        '<div class="filters" style="margin-top:.4rem">' +
          '<span class="badge ' + it.question.type + '">' + typeName(it.question.type) + '</span>' +
          (it.difficulty ? '<span class="tag">' + difficultyLabel(it.difficulty) + '</span>' : '') +
          (it.hasWrong ? '<span class="tag" style="color:var(--bad)">' + (it.wrongMastered ? '已掌握' : '错 ' + it.wrongCount) + '</span>' : '') +
          (it.reviewState ? '<span class="tag">' + (isReviewDue(it.reviewState) ? '待复习' : '已排期') + '</span>' : '') +
          (it.isFavorite ? '<span class="tag" style="color:var(--warn)">已收藏</span>' : '') +
        '</div>' +
        '<div class="muted small" style="margin-top:.35rem">' + esc(it.paperTitle) + ' · ' + (it.timesDone ? '正确率 ' + Math.round(it.correctRate*100) + '% · 做过 ' + it.timesDone + ' 次' : '未做过') + '</div>' +
        (it.note ? '<div class="muted small ellipsis" style="margin-top:.2rem">笔记：' + esc(it.note.replace(/\n/g," ")) + '</div>' : '') +
        (it.collectionNames.length ? '<div class="muted small ellipsis" style="margin-top:.2rem">专题：' + esc(it.collectionNames.join("、")) + '</div>' : '') +
      '</div>' +
      '<div class="row" style="gap:.3rem;flex:none">' +
        '<button class="btn-icon" data-sfav="' + esc(it.ref) + '" title="' + (it.isFavorite ? '取消收藏' : '收藏') + '" aria-label="' + (it.isFavorite ? '取消收藏' : '收藏') + '">' + (it.isFavorite ? '★' : '☆') + '</button>' +
        '<button class="btn-icon" data-srev="' + esc(it.ref) + '" title="' + (it.reviewState ? '移出复习' : '加入复习') + '" aria-label="' + (it.reviewState ? '移出复习' : '加入复习') + '">' + (it.reviewState ? '📌' : '➕') + '</button>' +
      '</div></div></div>';
  }).join("") + '</div>';
  $view.innerHTML = html;
  const rerender = () => { SQ.keyword = ($("#sq-kw") || {}).value !== undefined ? $("#sq-kw").value : SQ.keyword; go("search", SQ.favOnly ? { fav:"1" } : {}) };
  const $ = s => $view.querySelector(s);
  $("#sq-go").onclick = () => { SQ.keyword = $("#sq-kw").value; addRecentSearchWeb(SQ.keyword); go("search", SQ.favOnly ? { fav:"1" } : {}) };
  $("#sq-kw").onkeydown = e => { if(e.key === "Enter"){ $("#sq-go").onclick() } };
  $("#sq-filter").onclick = () => { SQ.showFilters = !SQ.showFilters; rerender() };
  if($("#sq-clear")) $("#sq-clear").onclick = () => { const kw = SQ.keyword; sqReset(); SQ.keyword = kw; SQ.favOnly = params.fav === "1"; if(SQ.favOnly) SQ.favorite = "yes"; rerender() };
  if($("#sq-paper")) $("#sq-paper").onchange = e => { SQ.paperId = e.target.value; rerender() };
  if($("#sq-sort")) $("#sq-sort").onchange = e => { SQ.sort = e.target.value; rerender() };
  $view.querySelectorAll("[data-qf]").forEach(el => el.onclick = () => {
    const [k, v] = el.dataset.qf.split(/:(.*)/s);
    if(k === "subject") SQ.subject = SQ.subject === v ? "" : v;
    else if(k === "difficulty") SQ.difficulty = SQ.difficulty.includes(v) ? [] : [v];
    else SQ[k] = SQ[k] === v ? "" : v;
    rerender();
  });
  $view.querySelectorAll("[data-qm]").forEach(el => el.onclick = () => {
    const [k, v] = el.dataset.qm.split(/:(.*)/s);
    const list = SQ[k]; const i = list.indexOf(v);
    if(i >= 0) list.splice(i, 1); else list.push(v);
    rerender();
  });
  $view.querySelectorAll("[data-qs]").forEach(el => el.onclick = () => {
    const [k, v] = el.dataset.qs.split(/:(.*)/s);
    SQ[k] = SQ[k] === v ? "" : v; rerender();
  });
  if($("#sq-clear-recent")) $("#sq-clear-recent").onclick = () => { DB.study.recentSearches = []; saveDB(); rerender() };
  $view.querySelectorAll("[data-recent]").forEach(el => el.onclick = () => { SQ.keyword = el.dataset.recent; go("search", SQ.favOnly ? { fav:"1" } : {}) });
  $view.querySelectorAll("[data-sref]").forEach(el => {
    el.onclick = () => go("qdetail", { ref: el.dataset.sref });
  });
  $view.querySelectorAll("[data-sfav]").forEach(b => b.onclick = e => { e.stopPropagation(); toggleFavWeb(b.dataset.sfav); rerender() });
  $view.querySelectorAll("[data-srev]").forEach(b => b.onclick = e => {
    e.stopPropagation(); const ref = b.dataset.srev;
    if(DB.study.reviewStates[ref]){ removeFromReviewWeb(ref); toast("已移出复习", "ok") }
    else { addToReviewWeb(ref); toast("已加入复习队列", "ok") }
    rerender();
  });
  const build = mode => {
    const kind = SQ.favOnly ? "favorite" : "filtered";
    const built = buildPracticeWeb(items, kind, sqPracticeFilter(), "", SQ.favOnly ? "收藏练习" : "专项练习", 0, "original", mode);
    if(!built){ toast("没有可练习的题目", "warn"); return }
    addRecentSearchWeb(SQ.keyword);
    startBuiltPracticeWeb(built);
  };
  $("#sq-practice").onclick = () => build("practice");
  $("#sq-exam").onclick = () => build("exam");
};

ROUTES.qdetail = function(params){
  const ref = params.ref || "";
  const hit = refQuestionWeb(ref);
  if(!hit){ $view.innerHTML = emptyBox("🔍", "题目不存在", "原试卷可能已被删除", '<button class="btn p" onclick="go(\'home\')">返回首页</button>'); return }
  const p = hit.paper, q = hit.question;
  const st = uqState(ref);
  const w = (DB.wrong || []).find(x => qref(x.paperId || "", (x.question && x.question.id) || "") === ref);
  const rs = DB.study.reviewStates[ref] || null;
  const cols = collectionsContaining(ref).map(c => c.id);
  const ans = displayAnswer(q);
  const tabHref = location.href.split("#")[0] + "#/qdetail?ref=" + encodeURIComponent(ref);
  const kpsAll = activeKpsWeb();
  const linkedIds = kpPointsForRefWeb(ref).map(k => k.id);
  const tagSuggest = (q.tags || []).map(t => String(t).trim()).filter(t => t && !isInvalidTagWeb(t) && !linkedIds.some(id => {
    const k = kpsAll.find(x => x.id === id); return k && (k.name === t || (k.aliases || []).includes(t));
  }));
  const refR = resolveRefWeb(ref);
  const latestA = (DB.aiAnalyses || []).filter(a => resolveRefWeb(a.questionRef) === refR)
    .sort((x,y) => (Date.parse(y.createdAt)||0) - (Date.parse(x.createdAt)||0))[0] || null;
  const cutText = (s, n) => { s = String(s === undefined || s === null ? "" : s); return s.length > n ? s.slice(0, n) + "…" : s; };
  $view.innerHTML =
    '<div class="row" style="margin-bottom:.7rem"><button class="btn s g" data-back>← 返回</button><span class="grow"></span>' +
      '<a class="btn s g" data-newtab target="_blank" rel="noopener" href="' + esc(tabHref) + '">↗ 新标签页</a>' +
      '<button class="btn s g" data-ai>🤖 AI 讲解</button>' +
      '<button class="btn s" data-fav>' + (st.isFavorite ? '★ 已收藏' : '☆ 收藏') + '</button></div>' +
    '<div class="card pad" style="margin-bottom:.9rem">' +
      '<div class="muted small" style="margin-bottom:.3rem">' + esc(p.title) + (p.subject ? ' · ' + esc(p.subject) : '') + '</div>' +
      '<div class="filters" style="margin-bottom:.6rem"><span class="badge ' + q.type + '">' + typeName(q.type) + '</span>' +
        '<span class="tag">' + (q.score || 5) + ' 分</span>' + (st.difficulty ? '<span class="tag">' + difficultyLabel(st.difficulty) + '</span>' : '') +
        (w ? '<span class="tag">错 ' + (w.wrongCount||1) + ' 次 · ' + (w.mastered ? '已掌握' : '未掌握') + '</span>' : '') + '</div>' +
      '<div style="line-height:1.75">' + rich(q.question) + '</div>' +
      ((q.options && q.options.length) ? '<div style="margin-top:.6rem">' + q.options.map((o,i) => '<div class="row" style="gap:.5rem;padding:.2rem 0"><span class="badge gray">' + LETTERS[i] + '</span><span>' + rich(String(o)) + '</span></div>').join("") + '</div>' : '') +
      (q.tags && q.tags.length ? '<div class="filters" style="margin-top:.6rem">' + q.tags.map(t => '<span class="tag">#' + esc(t) + '</span>').join("") + '</div>' : '') +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">答案与解析</h3>' +
      '<div style="font-weight:700;color:var(--ok);margin-bottom:.4rem">参考答案：' + esc(ans) + '</div>' +
      (q.explanation ? '<div class="muted" style="line-height:1.7">' + rich(q.explanation) + '</div>' : '<div class="muted small">这道题没有解析</div>') +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .6rem;font-size:.95rem">知识点</h3>' +
      (kpsAll.length
        ? '<div class="filters">' + kpsAll.map(k => '<span class="chip' + (linkedIds.includes(k.id) ? ' on' : '') + '" data-kp="' + esc(k.id) + '">' + esc(k.name) + '</span>').join("") + '</div>'
        : '<div class="hint">还没有知识点，可在「知识点」页新建，或点击下方按钮把题目标签转为知识点。</div>') +
      '<div class="row" style="gap:.4rem;margin-top:.6rem;flex-wrap:wrap">' +
        '<button class="btn s" id="q-kptags"' + (tagSuggest.length ? '' : ' disabled') + '>🏷 标签建议关联' + (tagSuggest.length ? '（' + tagSuggest.length + '）' : '') + '</button>' +
        '<button class="btn s g" id="q-kpmanage">管理知识点</button></div>' +
      '<div class="hint" style="margin-top:.4rem">点击知识点可手动关联 / 取消；标签只是建议，点击后才会写入关联。</div></div>' +
    (latestA ? '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">最近 AI 错题分析</h3>' +
      (analysisQuestionChangedWeb(latestA) ? '<div class="hint" style="margin-bottom:.3rem;color:#c2410c">题目内容已修改，以下分析基于旧快照。</div>' : '') +
      '<div class="filters" style="margin-bottom:.4rem"><span class="badge warn">' + esc(ANALYSIS_ERROR_LABELS[latestA.userCorrectedType || analysisNormalizeTypeWeb(latestA.analysis && latestA.analysis.errorType)] || "无法确定") + '</span>' +
        '<span class="tag">' + (latestA.userAnswer ? '你的作答：' + esc(latestA.userAnswer) : '未作答') + '</span></div>' +
      (latestA.analysis.reason ? '<div class="small"><b>错因：</b>' + esc(cutText(latestA.analysis.reason, 110)) + '</div>' : '') +
      (latestA.analysis.memoryTip ? '<div class="small" style="margin-top:.25rem"><b>技巧：</b>' + esc(cutText(latestA.analysis.memoryTip, 90)) + '</div>' : '') +
      '<div class="row" style="margin-top:.5rem"><button class="btn s g" id="q-aianalysis">查看完整分析</button></div></div>' : '') +
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .6rem;font-size:.95rem">我的学习记录</h3>' +
      '<div class="field"><label class="label">个人难度</label><div class="filters">' +
        [["","未设置"],["easy","简单"],["medium","中等"],["hard","困难"]].map(o => '<span class="chip' + (st.difficulty === o[0] ? ' on' : '') + '" data-diff="' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label" for="q-note">我的笔记（自动保存，不修改原解析）</label>' +
        '<textarea class="textarea" id="q-note" aria-label="我的笔记" placeholder="写下自己的理解、易错点…" style="min-height:6rem">' + esc(st.note || "") + '</textarea>' +
        (st.updatedAt ? '<div class="hint">最近修改：' + fmtDateShort(Date.parse(st.updatedAt) || Date.now()) + '</div>' : '') + '</div>' +
      '<div class="field"><label class="label">专题夹（可同时加入多个）</label><div class="filters">' +
        (activeCollections().length ? activeCollections().map(c => '<span class="chip' + (cols.includes(c.id) ? ' on' : '') + '" data-col="' + c.id + '">' + esc(c.name) + '</span>').join("") : '<span class="muted small">还没有专题，可在「题库 → 专题夹」新建</span>') + '</div></div>' +
      '<div class="field"><label class="label">间隔复习</label>' +
        (rs ? '<div class="alert info"><span class="ai">🔁</span><div>' + (rs.lastReviewedAt ? '上次评价 ' + reviewRatingLabel(rs.lastRating) + ' · 间隔 ' + rs.intervalDays + ' 天 · 下次 ' + fmtDateShort(Date.parse(rs.nextReviewAt) || Date.now()) : '已加入复习队列，尚未评价') + '</div></div>' : '<div class="hint">任何题目都可以加入复习，不要求先做错；删除错题不会影响复习状态。</div>') +
      '</div>' +
      '<div class="btn-group">' +
        (rs ? '<button class="btn d s" id="q-unreview">移出复习</button>' : '<button class="btn p s" id="q-addrev">➕ 加入复习</button>') +
        (rs && isReviewDue(rs) ? '<button class="btn s" id="q-gorev">▶ 现在复习</button>' : '') +
      '</div>' +
    '</div>';
  const $ = s => $view.querySelector(s);
  $("[data-back]").onclick = () => go("home");
  $("[data-fav]").onclick = () => { toggleFavWeb(ref); go("qdetail", { ref }) };
  $("[data-ai]").onclick = () => openAIChat(q, { label: "题目 · " + p.title, question: q.question, userAnswer: "", answerText: ans });
  $view.querySelectorAll("[data-diff]").forEach(el => el.onclick = () => { setDifficultyWeb(ref, el.dataset.diff); go("qdetail", { ref }) });
  $("#q-note").onchange = e => { setNoteWeb(ref, e.target.value); toast("笔记已保存", "ok") };
  $view.querySelectorAll("[data-col]").forEach(el => el.onclick = () => { toggleCollection(ref, el.dataset.col); go("qdetail", { ref }) });
  $view.querySelectorAll("[data-kp]").forEach(el => el.onclick = () => {
    let ids = kpPointsForRefWeb(ref).map(k => k.id);
    const id = el.dataset.kp;
    if(ids.includes(id)) ids = ids.filter(x => x !== id); else ids.push(id);
    setRefKpsWeb(ref, ids, "manual", 1); go("qdetail", { ref });
  });
  if($("#q-kptags")) $("#q-kptags").onclick = () => {
    const n = linkTagsKpsWeb(ref);
    toast(n > 0 ? "已把 " + n + " 个标签补充为知识点，可在知识点页管理" : "标签已全部关联", "ok");
    go("qdetail", { ref });
  };
  if($("#q-kpmanage")) $("#q-kpmanage").onclick = () => go("knowledge");
  if($("#q-aianalysis")) $("#q-aianalysis").onclick = () => openWrongAnalysisWeb(ref, q, latestA ? latestA.userAnswer : "", latestA ? (latestA.attemptId || "") : "");
  if($("#q-addrev")) $("#q-addrev").onclick = () => { addToReviewWeb(ref); toast("已加入复习队列", "ok"); go("qdetail", { ref }) };
  if($("#q-unreview")) $("#q-unreview").onclick = async () => {
    const ok = await confirmBox({ title:"移出复习", text:"将同时清除这道题的复习历史，确定？", okText:"移出", danger:true });
    if(!ok) return; removeFromReviewWeb(ref); toast("已移出复习", "ok"); go("qdetail", { ref });
  };
  if($("#q-gorev")) $("#q-gorev").onclick = () => startReviewWeb([ref], "单题复习");
};

ROUTES.collections = function(){
  const items = searchItemsWeb();
  const cols = activeCollections();
  const cardHtml = cols.map(c => {
    const refs = new Set(collectionRefs(c.id));
    const inside = items.filter(it => refs.has(it.ref));
    const done = inside.filter(it => it.timesDone > 0);
    const rate = done.length ? done.reduce((n,it) => n + it.correctRate, 0) / done.length : 0;
    return '<div class="card pad" style="margin-bottom:.6rem" data-col="' + c.id + '">' +
      '<div class="between"><div><b>' + esc(c.name) + '</b><span class="badge gray" style="margin-left:.4rem">' + inside.length + ' 题</span></div>' +
      '<div class="row" style="gap:.3rem"><button class="btn s g" data-cedit="' + c.id + '">编辑</button><button class="btn d s" data-cdel="' + c.id + '">删除</button></div></div>' +
      (c.description ? '<div class="muted small" style="margin-top:.3rem">' + esc(c.description) + '</div>' : '') +
      '<div class="muted small" style="margin-top:.35rem">已做 ' + done.length + ' 题 · 平均正确率 ' + Math.round(rate * 100) + '%</div>' +
      '<div class="btn-group" style="margin-top:.5rem"><button class="btn p s" data-cprac="' + c.id + '">▶ 练习本专题</button><button class="btn s" data-csmart="' + c.id + '">✨ 智能组卷</button></div>' +
    '</div>';
  }).join("");
  $view.innerHTML =
    '<div class="between" style="margin-bottom:.7rem"><span class="muted small">一题可同时属于多个专题；删除专题不删除题目与笔记。</span>' +
      '<button class="btn p s" id="col-new">＋ 新建专题</button></div>' +
    (cols.length ? cardHtml : emptyBox("📁", "还没有专题", "新建一个专题，把搜索到或做错的题收进来", '<button class="btn p" id="col-new2">新建专题</button>'));
  const $ = s => $view.querySelector(s);
  const create = async () => {
    const name = await promptBox({ title:"新建专题", placeholder:"如：考试重点" });
    if(!name) return;
    const desc = await promptBox({ title:"专题说明（可选）", placeholder:"这个专题收纳什么题" });
    createCollection(name, desc || "", "orange"); toast("已新建专题", "ok"); go("collections");
  };
  if($("#col-new")) $("#col-new").onclick = create;
  if($("#col-new2")) $("#col-new2").onclick = create;
  $view.querySelectorAll("[data-cedit]").forEach(b => b.onclick = async e => {
    e.stopPropagation(); const id = b.dataset.cedit; const c = DB.study.collections.find(x => x.id === id); if(!c) return;
    const name = await promptBox({ title:"编辑专题名称", value:c.name });
    if(!name) return;
    const desc = await promptBox({ title:"编辑专题说明", value:c.description || "" });
    updateCollection(id, name, desc || "", c.color); toast("已保存", "ok"); go("collections");
  });
  $view.querySelectorAll("[data-cdel]").forEach(b => b.onclick = async e => {
    e.stopPropagation(); const id = b.dataset.cdel; const c = DB.study.collections.find(x => x.id === id);
    const ok = await confirmBox({ title:"删除专题？", text:"只删除专题与成员关系，原始题目、收藏、笔记与复习状态都会保留。", okText:"删除", danger:true });
    if(!ok) return; deleteCollection(id); toast("已删除专题", "ok"); go("collections");
  });
  $view.querySelectorAll("[data-cprac]").forEach(b => b.onclick = e => {
    e.stopPropagation(); const id = b.dataset.cprac; const c = activeCollections().find(x => x.id === id); if(!c) return;
    const refs = new Set(collectionRefs(id));
    const inside = items.filter(it => refs.has(it.ref));
    const built = buildPracticeWeb(inside, "collection", {}, id, "专题练习 · " + c.name, 0, "original", "practice");
    if(!built){ toast("专题里还没有题目", "warn"); return }
    startBuiltPracticeWeb(built);
  });
  $view.querySelectorAll("[data-csmart]").forEach(b => b.onclick = e => {
    e.stopPropagation(); const id = b.dataset.csmart;
    go("smart", { preset:"balanced", collectionId:id, source:"collection" });
  });
  $view.querySelectorAll("[data-col]").forEach(el => el.onclick = () => go("collection", { id: el.dataset.col }));
};

ROUTES.collection = function(params){
  const id = params.id || "";
  const c = activeCollections().find(x => x.id === id);
  if(!c){ $view.innerHTML = emptyBox("📁", "专题不存在", "可能已被删除", '<button class="btn p" onclick="go(\'collections\')">返回专题夹</button>'); return }
  const refs = new Set(collectionRefs(id));
  const items = searchItemsWeb().filter(it => refs.has(it.ref));
  const done = items.filter(it => it.timesDone > 0);
  const rate = done.length ? done.reduce((n,it) => n + it.correctRate, 0) / done.length : 0;
  $view.innerHTML =
    '<div class="row" style="margin-bottom:.7rem"><button class="btn s g" id="c-back">← 专题夹</button><span class="grow"></span>' +
      '<button class="btn s g" id="c-edit">编辑</button><button class="btn d s" id="c-del">删除</button></div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h2 style="margin:0 0 .3rem;font-size:1.1rem">' + esc(c.name) + '</h2>' +
      (c.description ? '<div class="muted small" style="margin-bottom:.5rem">' + esc(c.description) + '</div>' : '') +
      '<div class="stat-grid" style="margin-bottom:.7rem"><div class="stat p"><div class="stat-v">' + items.length + '</div><div class="stat-l">题目</div></div>' +
      '<div class="stat"><div class="stat-v">' + done.length + '</div><div class="stat-l">已做</div></div>' +
      '<div class="stat ok"><div class="stat-v">' + Math.round(rate * 100) + '%</div><div class="stat-l">平均正确率</div></div></div>' +
      '<div class="row" style="gap:.5rem;flex-wrap:wrap"><button class="btn p" id="c-prac"' + (items.length ? '' : ' disabled') + '>▶ 练习本专题</button>' +
        '<button class="btn" id="c-smart"' + (items.length ? '' : ' disabled') + '>✨ 智能组卷（本专题）</button></div></div>' +
    (items.length ? items.map(it => '<div class="card pad" style="margin-bottom:.6rem" data-ref="' + esc(it.ref) + '">' +
      '<div class="between" style="gap:.5rem"><div style="flex:1;min-width:0"><div class="li-t clamp2">' + plain(it.question.question, 140) + '</div>' +
      '<div class="filters" style="margin-top:.35rem"><span class="badge ' + it.question.type + '">' + typeName(it.question.type) + '</span>' +
      (it.isFavorite ? '<span class="tag">已收藏</span>' : '') + (it.hasWrong ? '<span class="tag">错 ' + it.wrongCount + '</span>' : '') + '</div>' +
      '<div class="muted small" style="margin-top:.25rem">' + esc(it.paperTitle) + ' · ' + (it.timesDone ? '正确率 ' + Math.round(it.correctRate*100) + '%' : '未做过') + '</div></div>' +
      '<button class="btn s g" data-rm="' + esc(it.ref) + '">移出</button></div></div>').join("")
      : emptyBox("📭", "专题里还没有题目", "在搜索页或题目详情里把题目加入这个专题"));
  const $ = s => $view.querySelector(s);
  $("#c-back").onclick = () => go("collections");
  $("#c-edit").onclick = async () => {
    const name = await promptBox({ title:"编辑专题名称", value:c.name }); if(!name) return;
    const desc = await promptBox({ title:"编辑专题说明", value:c.description || "" });
    updateCollection(id, name, desc || "", c.color); toast("已保存", "ok"); go("collection", { id });
  };
  $("#c-del").onclick = async () => {
    const ok = await confirmBox({ title:"删除专题？", text:"只删除专题与成员关系，原始题目与个人数据都会保留。", okText:"删除", danger:true });
    if(!ok) return; deleteCollection(id); toast("已删除专题", "ok"); go("collections");
  };
  $("#c-prac").onclick = () => {
    const built = buildPracticeWeb(items, "collection", {}, id, "专题练习 · " + c.name, 0, "original", "practice");
    if(!built){ toast("专题里还没有题目", "warn"); return }
    startBuiltPracticeWeb(built);
  };
  $("#c-smart").onclick = () => go("smart", { preset:"balanced", collectionId:id, source:"collection" });
  $view.querySelectorAll("[data-rm]").forEach(b => b.onclick = e => {
    e.stopPropagation(); removeFromCollection(b.dataset.rm, id); toast("已从专题移除", "ok"); go("collection", { id });
  });
  $view.querySelectorAll("[data-ref]").forEach(el => el.onclick = () => go("qdetail", { ref: el.dataset.ref }));
};

ROUTES.review = function(){
  const snap = dailySnapshotWeb();
  const plan = DB.study.dailyPlan || defaultDailyPlan();
  const states = Object.keys(DB.study.reviewStates).map(ref => ({ ref, st:DB.study.reviewStates[ref], hit:refQuestionWeb(ref) })).filter(x => x.hit);
  const due = states.filter(x => isReviewDue(x.st)).sort((a,b) => (isReviewOverdue(b.st) ? 1 : 0) - (isReviewOverdue(a.st) ? 1 : 0) || (Date.parse(a.st.nextReviewAt)||0) - (Date.parse(b.st.nextReviewAt)||0));
  const dueLimit = Math.max(1, +plan.reviewLimit || 50);
  const dueToday = due.slice(0, dueLimit);
  const upcoming = states.filter(x => !isReviewDue(x.st)).sort((a,b) => (Date.parse(a.st.nextReviewAt)||0) - (Date.parse(b.st.nextReviewAt)||0)).slice(0, 10);
  const events = (DB.study.reviewEvents || []).slice().sort((a,b) => (Date.parse(b.reviewedAt)||0) - (Date.parse(a.reviewedAt)||0)).slice(0, 30);
  const label = ref => { const h = refQuestionWeb(ref); return h ? plain(h.question.question, 46) : ref };
  $view.innerHTML =
    '<div class="hero"><h2>间隔复习</h2><p>按记忆情况安排下次复习：先主动回忆，再看答案与解析，最后评价记得怎么样。</p>' +
      '<div class="hs"><div><b>' + dueToday.length + '</b><span>待复习</span></div><div><b>' + dueToday.filter(x => isReviewOverdue(x.st)).length + '</b><span>已逾期</span></div>' +
      '<div><b>' + (snap.record.reviewedCount || 0) + '</b><span>今日已复习</span></div><div><b>' + snap.streakDays + '</b><span>连续天数</span></div></div></div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><div class="btn-group">' +
      '<button class="btn p" id="rv-start"' + (dueToday.length ? '' : ' disabled') + '>▶ 开始今日复习' + (dueToday.length ? '（' + dueToday.length + '）' : '') + '</button>' +
      '<button class="btn" id="rv-addwrong">➕ 未掌握错题加入复习</button>' +
      '<button class="btn g" id="rv-plan">⚙️ 学习计划</button></div>' +
      (due.length ? '<div class="hint" style="margin-top:.5rem">到期题目 ' + due.length + ' 道' + (dueToday.filter(x => isReviewOverdue(x.st)).length ? '，其中逾期 ' + dueToday.filter(x => isReviewOverdue(x.st)).length + ' 道' : '') + '；每日复习上限 ' + dueLimit + ' 道' + (due.length > dueToday.length ? '，今日安排 ' + dueToday.length + ' 道' : '') + '。</div>' : '<div class="hint" style="margin-top:.5rem">今天没有到期复习，可以提前看看已排期的题，或把错题 / 收藏题加入复习。</div>') + '</div>' +
    '<div class="section-title"><span class="bar"></span>到期题目 <span class="badge gray">' + due.length + '</span></div>' +
    (due.length ? '<div id="rv-due">' + due.slice(0, 12).map(x => '<div class="card pad" style="margin-bottom:.5rem" data-rref="' + esc(x.ref) + '">' +
      '<div class="between"><div style="flex:1;min-width:0"><div class="clamp2">' + plain(x.hit.question.question, 90) + '</div>' +
      '<div class="muted small" style="margin-top:.25rem">' + esc(x.hit.paper.title) + ' · ' + (isReviewOverdue(x.st) ? '已逾期' : '今天到期') + ' · 上次 ' + reviewRatingLabel(x.st.lastRating || "") + '</div></div>' +
      '<button class="btn s p" data-rgo="' + esc(x.ref) + '">复习</button></div></div>').join("") + '</div>' : '') +
    (upcoming.length ? '<div class="section-title"><span class="bar"></span>已排期</div>' + '<div>' + upcoming.map(x => '<div class="card pad" style="margin-bottom:.5rem" data-rref="' + esc(x.ref) + '">' +
      '<div class="between"><div style="flex:1;min-width:0"><div class="clamp2">' + plain(x.hit.question.question, 80) + '</div>' +
      '<div class="muted small" style="margin-top:.25rem">' + esc(x.hit.paper.title) + ' · 下次 ' + fmtDateShort(Date.parse(x.st.nextReviewAt) || Date.now()) + ' · 间隔 ' + x.st.intervalDays + ' 天</div></div>' +
      '<span class="badge gray">已排期</span></div></div>').join("") + '</div>' : '') +
    '<div class="section-title"><span class="bar"></span>复习历史 <span class="badge gray">' + (DB.study.reviewEvents || []).length + '</span></div>' +
    (events.length ? events.map(e => '<div class="card pad" style="margin-bottom:.5rem"><div class="between"><div style="flex:1;min-width:0">' +
      '<div class="clamp2">' + esc(label(e.questionRef)) + '</div>' +
      '<div class="muted small" style="margin-top:.25rem">' + fmtDateShort(Date.parse(e.reviewedAt) || Date.now()) + ' · 间隔 ' + (e.prevIntervalDays || 0) + ' → ' + (e.newIntervalDays || 0) + ' 天 · 阶段 ' + (e.prevStage || 0) + ' → ' + (e.newStage || 0) + '</div></div>' +
      '<span class="badge ' + (e.rating === "again" ? "bad" : (e.rating === "hard" ? "warn" : (e.rating === "easy" ? "ok" : "p"))) + '">' + reviewRatingLabel(e.rating) + '</span></div></div>').join("")
      : '<div class="muted small" style="padding:.6rem 0">还没有复习记录</div>');
  const $ = s => $view.querySelector(s);
  $("#rv-start").onclick = () => startReviewWeb(dueToday.map(x => x.ref), "今日复习");
  $("#rv-plan").onclick = () => go("plan");
  $("#rv-addwrong").onclick = () => {
    let added = 0;
    (DB.wrong || []).forEach(w => { if(w.mastered) return; const ref = qref(w.paperId || "", (w.question && w.question.id) || ""); if(!DB.study.reviewStates[ref]){ DB.study.reviewStates[ref] = freshReviewState(ref, true); added++ } });
    saveDB(true); toast(added ? "已把 " + added + " 道未掌握错题加入复习" : "未掌握错题都已在复习队列中", "ok"); go("review");
  };
  $view.querySelectorAll("[data-rgo]").forEach(b => b.onclick = e => { e.stopPropagation(); startReviewWeb([b.dataset.rgo], "单题复习") });
  $view.querySelectorAll("[data-rref]").forEach(el => el.onclick = () => go("qdetail", { ref: el.dataset.rref }));
};

let RS_STATE = null;
ROUTES.reviewSession = function(params){
  let refs = [];
  try{ refs = JSON.parse(params.refs || "[]") }catch(e){ refs = [] }
  const key = (params.title || "") + "|" + refs.join(",");
  if(!RS_STATE || RS_STATE.key !== key) RS_STATE = { key, refs, index:0, revealed:false, selected:[], doneCount:0, finished:false };
  const st = RS_STATE;
  if(!refs.length || st.index >= refs.length) st.finished = true;
  const hit = st.finished ? null : refQuestionWeb(refs[st.index]);
  if(!hit && !st.finished){ st.finished = true }
  const rerender = () => render();
  if(st.finished){
    $view.innerHTML = '<div class="card pad" style="text-align:center;padding:2rem 1rem"><div style="font-size:2.2rem">✅</div>' +
      '<h2 style="margin:.5rem 0">' + (st.doneCount ? "本次复习完成" : "没有可复习的题目") + '</h2>' +
      '<p class="muted">' + (st.doneCount ? "共评价 " + st.doneCount + " 道题，新的复习时间已按评价排好。" : "到期题目可能已复习，或原试卷已被删除。") + '</p>' +
      '<div class="btn-group" style="justify-content:center"><button class="btn p" id="rs-done">返回复习</button></div></div>';
    $view.querySelector("#rs-done").onclick = () => { RS_STATE = null; go("review") };
    return;
  }
  const p = hit.paper, q = hit.question;
  const cur = st.index;
  let optsHtml = "";
  if(q.type === "single" || q.type === "multi" || q.type === "judge"){
    const opts = q.type === "judge" ? [{ k:"A", v:"true", t:"正确" }, { k:"B", v:"false", t:"错误" }] : (q.options || []).map((t,i) => ({ k:LETTERS[i], v:LETTERS[i], t:String(t) }));
    optsHtml = '<div class="opts">' + opts.map(o => '<button type="button" class="opt' + (q.type === "multi" ? " multi" : "") + (st.selected.includes(o.k) ? " sel" : "") + '" data-opt="' + o.k + '">' +
      '<span class="k">' + o.k + '</span><span class="ot">' + rich(o.t) + '</span></button>').join("") + '</div>' +
      '<div class="hint" style="margin-top:.4rem">可点选自测；也可以直接回忆后看答案。</div>';
  } else {
    optsHtml = '<div class="hint">填空题 / 简答题：先在草稿或心里作答，再查看参考答案。</div>';
  }
  let html = '<div class="row" style="margin-bottom:.7rem"><button class="btn s g" id="rs-exit">✕ 退出复习</button><span class="grow"></span><span class="badge p">第 ' + (cur + 1) + ' / ' + refs.length + ' 题</span></div>' +
    '<div class="progress" style="margin-bottom:.8rem"><i style="width:' + Math.round(cur / Math.max(1, refs.length) * 100) + '%"></i></div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><div class="filters" style="margin-bottom:.4rem"><span class="badge ' + q.type + '">' + typeName(q.type) + '</span>' +
      (isReviewOverdue(DB.study.reviewStates[refs[cur]]) ? '<span class="badge warn">已逾期</span>' : '') + '</div>' +
      '<div class="muted small" style="margin-bottom:.4rem">' + esc(p.title) + '</div>' +
      '<div style="line-height:1.75">' + rich(q.question) + '</div>' + optsHtml +
      (q.tags && q.tags.length ? '<div class="filters" style="margin-top:.5rem">' + q.tags.map(t => '<span class="tag">#' + esc(t) + '</span>').join("") + '</div>' : '') +
    '</div>';
  if(!st.revealed){
    html += '<div class="card pad" style="text-align:center"><button class="btn p l" id="rs-reveal">👁 显示答案与解析</button></div>';
  } else {
    html += '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .4rem;font-size:.95rem">参考答案</h3>' +
      '<div style="font-weight:700;color:var(--ok);margin-bottom:.4rem">' + esc(displayAnswer(q)) + '</div>' +
      (q.explanation ? '<div class="muted" style="line-height:1.7">' + rich(q.explanation) + '</div>' : '') + '</div>' +
      '<div class="card pad"><h3 style="margin:0 0 .6rem;font-size:.95rem">这次记得怎么样？</h3><div class="grid g2">' +
      [["again","忘记","完全不会，10 分钟后再来"],["hard","困难","很困难，间隔小幅增长"],["good","一般","基本记得，正常延长"],["easy","简单","非常熟悉，大幅延长"]].map(o =>
        '<button class="btn ' + (o[0] === "again" ? "d" : (o[0] === "easy" ? "p" : "")) + '" data-rate="' + o[0] + '" style="flex-direction:column;gap:.15rem;padding:.8rem .5rem">' +
        '<b>' + o[1] + '</b><span class="muted small" style="font-weight:400">' + o[2] + '</span></button>').join("") +
      '</div><div class="hint" style="margin-top:.5rem">评价只影响这道题的下次复习时间，不会修改原题或错题集。</div></div>';
  }
  $view.innerHTML = html;
  const $ = s => $view.querySelector(s);
  $("#rs-exit").onclick = () => { RS_STATE = null; go("review") };
  $view.querySelectorAll("[data-opt]").forEach(b => b.onclick = () => {
    const k = b.dataset.opt;
    if(q.type === "multi"){ const i = st.selected.indexOf(k); if(i >= 0) st.selected.splice(i,1); else st.selected.push(k); st.selected.sort() }
    else st.selected = [k];
    rerender();
  });
  if($("#rs-reveal")) $("#rs-reveal").onclick = () => { st.revealed = true; rerender() };
  $view.querySelectorAll("[data-rate]").forEach(b => b.onclick = () => {
    let correct = null;
    if(st.selected.length && (q.type === "single" || q.type === "multi" || q.type === "judge")){
      const ua = st.selected.join("");
      const g = gradeOne(q, ua);
      correct = g.correct === true;
    }
    reviewQuestionWeb(refs[st.index], b.dataset.rate, correct);
    st.doneCount++;
    st.index++;
    st.revealed = false;
    st.selected = [];
    if(st.index >= refs.length) st.finished = true;
    rerender();
  });
};

ROUTES.plan = function(){
  const plan = DB.study.dailyPlan || defaultDailyPlan();
  const snap = dailySnapshotWeb();
  const wdNames = ["一","二","三","四","五","六","日"];
  $view.innerHTML =
    '<div class="row" style="margin-bottom:.7rem"><span class="muted small">按学习日生成今日任务；需要多考试 / 阶段化备考请使用「备考计划」。</span><span class="grow"></span>' +
      '<button class="btn s g" id="pl-exams">📅 备考计划</button></div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h2 style="margin:0 0 .4rem;font-size:1.05rem">每日学习计划</h2>' +
      '<div class="stat-grid"><div class="stat p"><div class="stat-v">' + Math.max(snap.record.uniqueQuestionCount || 0, snap.record.reviewedCount || 0) + '/' + snap.target + '</div><div class="stat-l">今日进度</div></div>' +
      '<div class="stat warn"><div class="stat-v">' + snap.dueRefs.length + '</div><div class="stat-l">待复习</div></div>' +
      '<div class="stat"><div class="stat-v">' + snap.newRefs.length + '</div><div class="stat-l">新题</div></div>' +
      '<div class="stat ok"><div class="stat-v">' + snap.streakDays + '</div><div class="stat-l">连续天数</div></div></div></div>' +
    '<div class="card pad" style="margin-bottom:.9rem">' +
      '<div class="switch-row"><div class="sw-txt"><b>启用每日计划</b><span>按学习日生成今日任务</span></div><input type="checkbox" id="pl-enabled"' + (plan.enabled ? ' checked' : '') + '></div>' +
      '<div class="field"><label class="label" for="pl-target">每日题量（题）</label><input class="input" type="number" id="pl-target" min="1" max="300" value="' + (plan.dailyQuestionTarget || 30) + '"></div>' +
      '<div class="field"><label class="label" for="pl-min">每日学习时间（分钟）</label><input class="input" type="number" id="pl-min" min="1" max="300" value="' + (plan.dailyMinuteTarget || 20) + '"></div>' +
      '<div class="field"><label class="label" for="pl-new">每日新题上限</label><input class="input" type="number" id="pl-new" min="0" max="300" value="' + (plan.newQuestionLimit || 15) + '"></div>' +
      '<div class="field"><label class="label" for="pl-review">每日复习上限</label><input class="input" type="number" id="pl-review" min="1" max="300" value="' + (plan.reviewLimit || 50) + '"></div>' +
      '<div class="field"><label class="label" for="pl-exam">考试日期（可选，yyyy-MM-dd）</label><input class="input" id="pl-exam" placeholder="2026-06-07" value="' + esc(plan.examDate || "") + '"></div>' +
      '<div class="field"><label class="label">每周学习日</label><div class="filters" id="pl-days">' +
        wdNames.map((n,i) => '<span class="chip' + ((plan.weekdays || []).includes(i+1) ? ' on' : '') + '" data-day="' + (i+1) + '">周' + n + '</span>').join("") + '</div></div>' +
      '<button class="btn p" id="pl-save">保存学习计划</button>' +
      '<div class="hint" style="margin-top:.5rem">每日任务按「逾期复习 → 当天到期复习 → 未掌握错题 → 从未做过的新题」动态生成；同一道题当天重复作答 / 复习只计一次。</div>' +
    '</div>';
  const $ = s => $view.querySelector(s);
  $("#pl-exams").onclick = () => go("exams");
  $("#pl-save").onclick = () => {
    const p = DB.study.dailyPlan || defaultDailyPlan();
    p.enabled = $("#pl-enabled").checked;
    p.dailyQuestionTarget = Math.max(1, toNum($("#pl-target").value, 30));
    p.dailyMinuteTarget = Math.max(1, toNum($("#pl-min").value, 20));
    p.newQuestionLimit = Math.max(0, toNum($("#pl-new").value, 15));
    p.reviewLimit = Math.max(1, toNum($("#pl-review").value, 50));
    p.examDate = String($("#pl-exam").value || "").trim();
    p.weekdays = Array.from($view.querySelectorAll("#pl-days .chip.on")).map(el => +el.dataset.day);
    if(!p.weekdays.length) p.weekdays = [1,2,3,4,5,6,7];
    p.updatedAt = isoNow(); DB.study.dailyPlan = p; saveDB(true); toast("学习计划已保存", "ok"); go("plan");
  };
  $view.querySelectorAll("#pl-days .chip").forEach(el => el.onclick = () => el.classList.toggle("on"));
};

let BQ = { source:"all", collectionId:"", query:{ keyword:"", paperId:"", subject:"", types:[], tags:[], difficulty:[], wrongState:"", doneState:"" }, limit:20, order:"original", mode:"practice" };
ROUTES.builder = function(){
  const subjects = uniq(DB.papers.map(p => p.subject || "").filter(Boolean)).sort();
  const tags = allTags();
  const cols = activeCollections();
  const items = searchFilterWeb(searchItemsWeb(), BQ.query, null).filter(it => {
    if(BQ.source === "wrong") return it.hasWrong;
    if(BQ.source === "favorite") return it.isFavorite;
    if(BQ.source === "collection") return collectionRefs(BQ.collectionId).includes(it.ref);
    return true;
  });
  const will = BQ.limit > 0 ? Math.min(BQ.limit, items.length) : items.length;
  $view.innerHTML =
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">练习来源</h3><div class="filters">' +
      [["all","全部题库"],["wrong","错题"],["favorite","收藏"],["collection","专题"]].map(o => '<span class="chip' + (BQ.source === o[0] ? ' on' : '') + '" data-bsrc="' + o[0] + '">' + o[1] + '</span>').join("") + '</div>' +
      (BQ.source === "collection" ? '<div class="filters" style="margin-top:.5rem">' + (cols.length ? cols.map(c => '<span class="chip' + (BQ.collectionId === c.id ? ' on' : '') + '" data-bcol="' + c.id + '">' + esc(c.name) + '</span>').join("") : '<span class="muted small">还没有专题</span>') + '</div>' : '') +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">筛选条件</h3>' +
      '<div class="field"><label class="label" for="bq-kw">关键词</label><input class="input" id="bq-kw" placeholder="题干 / 答案 / 解析 / 标签" value="' + esc(BQ.query.keyword || "") + '"></div>' +
      '<div class="grid g2"><div class="field"><label class="label" for="bq-subj">科目</label><select class="input" id="bq-subj"><option value="">全部科目</option>' +
        subjects.map(s => '<option value="' + esc(s) + '"' + (BQ.query.subject === s ? ' selected' : '') + '>' + esc(s) + '</option>').join("") + '</select></div>' +
      '<div class="field"><label class="label" for="bq-paper">试卷</label><select class="input" id="bq-paper"><option value="">全部试卷</option>' +
        DB.papers.map(p => '<option value="' + esc(p.id) + '"' + (BQ.query.paperId === p.id ? ' selected' : '') + '>' + esc(p.title || "") + '</option>').join("") + '</select></div></div>' +
      '<div class="field"><label class="label">题型（可多选）</label><div class="filters">' +
        TYPE_ORDER.map(t => '<span class="chip' + (BQ.query.types.includes(t) ? ' on' : '') + '" data-bm="types:' + t + '">' + typeName(t) + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">个人难度</label><div class="filters">' +
        [["easy","简单"],["medium","中等"],["hard","困难"],["unset","未设置"]].map(o => '<span class="chip' + (BQ.query.difficulty.includes(o[0]) ? ' on' : '') + '" data-bm="difficulty:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      (tags.length ? '<div class="field"><label class="label">标签（命中任一）</label><div class="filters">' +
        tags.map(t => '<span class="chip' + (BQ.query.tags.includes(t) ? ' on' : '') + '" data-bm="tags:' + esc(t) + '">' + esc(t) + '</span>').join("") + '</div></div>' : '') +
      '<div class="field"><label class="label">错题状态</label><div class="filters">' +
        [["","全部"],["wrong","错过"],["unmastered","未掌握"],["mastered","已掌握"]].map(o => '<span class="chip' + (BQ.query.wrongState === o[0] ? ' on' : '') + '" data-bs="wrongState:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
      '<div class="field"><label class="label">做题状态</label><div class="filters">' +
        [["","全部"],["undone","未做过"],["done","做过"],["wrong","做错"],["correct","做对"]].map(o => '<span class="chip' + (BQ.query.doneState === o[0] ? ' on' : '') + '" data-bs="doneState:' + o[0] + '">' + o[1] + '</span>').join("") + '</div></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">组卷设置</h3>' +
      '<div class="field"><label class="label" for="bq-limit">题目数量（0 = 全部）</label><input class="input" type="number" id="bq-limit" min="0" max="300" value="' + BQ.limit + '"></div>' +
      '<div class="field"><label class="label">题目顺序</label><div class="seg" id="bq-order">' +
        [["original","顺序"],["random","随机"],["weak","薄弱优先"]].map(o => '<button data-o="' + o[0] + '"' + (BQ.order === o[0] ? ' class="on"' : '') + '>' + o[1] + '</button>').join("") + '</div></div>' +
      '<div class="field"><label class="label">答题模式</label><div class="seg" id="bq-mode">' +
        [["practice","练习"],["exam","考试"]].map(o => '<button data-m="' + o[0] + '"' + (BQ.mode === o[0] ? ' class="on"' : '') + '>' + o[1] + '</button>').join("") + '</div></div>' +
    '</div>' +
    '<div class="sticky-act"><span class="muted small">将生成 <b>' + will + '</b> 题</span><span class="grow"></span>' +
      '<button class="btn g" id="bq-smart">✨ 智能组卷</button>' +
      '<button class="btn p" id="bq-go"' + (will ? '' : ' disabled') + '>生成并开始 →</button></div>';
  const $ = s => $view.querySelector(s);
  const syncFields = () => {
    BQ.query.keyword = ($("#bq-kw") || {}).value || BQ.query.keyword || "";
    if($("#bq-subj")) BQ.query.subject = $("#bq-subj").value;
    if($("#bq-paper")) BQ.query.paperId = $("#bq-paper").value;
    if($("#bq-limit")) BQ.limit = Math.max(0, toNum($("#bq-limit").value, 20));
  };
  const rerender = () => { syncFields(); go("builder") };
  $view.querySelectorAll("[data-bsrc]").forEach(el => el.onclick = () => { BQ.source = el.dataset.bsrc; if(BQ.source === "collection" && !BQ.collectionId) BQ.collectionId = cols[0] ? cols[0].id : ""; rerender() });
  $view.querySelectorAll("[data-bcol]").forEach(el => el.onclick = () => { BQ.collectionId = el.dataset.bcol; rerender() });
  $view.querySelectorAll("[data-bm]").forEach(el => el.onclick = () => { const [k,v] = el.dataset.bm.split(/:(.*)/s); const list = BQ.query[k]; const i = list.indexOf(v); if(i>=0) list.splice(i,1); else list.push(v); rerender() });
  $view.querySelectorAll("[data-bs]").forEach(el => el.onclick = () => { const [k,v] = el.dataset.bs.split(/:(.*)/s); BQ.query[k] = BQ.query[k] === v ? "" : v; rerender() });
  $view.querySelectorAll("#bq-order button").forEach(b => b.onclick = () => { BQ.order = b.dataset.o; rerender() });
  $view.querySelectorAll("#bq-mode button").forEach(b => b.onclick = () => { BQ.mode = b.dataset.m; rerender() });
  if($("#bq-subj")) $("#bq-subj").onchange = rerender;
  if($("#bq-paper")) $("#bq-paper").onchange = rerender;
  if($("#bq-kw")) $("#bq-kw").onchange = rerender;
  $("#bq-smart").onclick = () => {
    syncFields();
    const srcMap = { all:"bank", wrong:"wrong", favorite:"favorite", collection:"collection" };
    const p = { preset:"balanced" };
    if(BQ.source === "collection" && BQ.collectionId){ p.source = "collection"; p.collectionId = BQ.collectionId }
    else if(BQ.source !== "all") p.source = srcMap[BQ.source];
    go("smart", p);
  };
  $("#bq-go").onclick = () => {
    syncFields();
    const filtered = searchFilterWeb(searchItemsWeb(), BQ.query, null).filter(it => {
      if(BQ.source === "wrong") return it.hasWrong;
      if(BQ.source === "favorite") return it.isFavorite;
      if(BQ.source === "collection") return collectionRefs(BQ.collectionId).includes(it.ref);
      return true;
    });
    const kind = BQ.source === "all" ? (BQ.order === "random" && !BQ.query.keyword ? "random" : "filtered") : BQ.source;
    const titleMap = { wrong:"错题重练", favorite:"收藏练习", collection:"专题练习", filtered:"专项练习", random:"随机练习" };
    const built = buildPracticeWeb(filtered, kind, practiceFiltersWeb(BQ.query), BQ.collectionId, titleMap[kind] || "专项练习", BQ.limit, BQ.order, BQ.mode);
    if(!built){ toast("当前条件下没有题目，放宽筛选试试", "warn"); return }
    startBuiltPracticeWeb(built);
  };
};

/* 学习数据云端合并（与原生 StudyMerge 同一策略） */
function studyMergeState(a, b){
  if(!a) return Object.assign({}, b);
  const ua = Date.parse(a.updatedAt) || 0, ub = Date.parse(b.updatedAt) || 0;
  const m = Object.assign({}, ub > ua ? b : a);
  if(ua === ub){
    m.isFavorite = !!(a.isFavorite || b.isFavorite);
    if(a.note && b.note && a.note !== b.note) m.note = a.note + "\n\n【冲突副本】\n" + b.note;
    else if(!m.note) m.note = a.note || b.note || "";
  }
  const created = [a.createdAt, b.createdAt].filter(Boolean).sort();
  m.createdAt = created[0] || m.createdAt || isoNow();
  const upd = [a.updatedAt, b.updatedAt].filter(Boolean).sort();
  m.updatedAt = upd[upd.length-1] || m.updatedAt || isoNow();
  m.id = m.id || a.id || b.id; m.paperId = m.paperId || a.paperId || b.paperId || ""; m.questionId = m.questionId || a.questionId || b.questionId || "";
  return m;
}
function studyMergeCollections(localArr, remoteArr){
  const out = (localArr || []).map(c => Object.assign({}, c)); let changed = false;
  (remoteArr || []).forEach(r => {
    if(!r || !r.id) return;
    const i = out.findIndex(c => c.id === r.id);
    if(i < 0){ out.push(Object.assign({}, r)); changed = true; return }
    const l = out[i], ul = Date.parse(l.updatedAt) || 0, ur = Date.parse(r.updatedAt) || 0;
    if(ur > ul || (ur === ul && r.deletedAt && !l.deletedAt)){ out[i] = Object.assign({}, r); changed = true }
  });
  return { list:out, changed };
}
function studyMergeItems(localObj, remoteArr){
  const out = {}; Object.keys(localObj || {}).forEach(k => { out[k] = Object.assign({}, localObj[k]) }); let changed = false;
  (remoteArr || []).forEach(r => {
    if(!r) return;
    const key = r.id || (r.collectionId + "|" + r.questionRef); if(!key) return;
    const l = out[key];
    if(!l){ out[key] = Object.assign({}, r, { id:key }); changed = true; return }
    const ul = Date.parse(l.updatedAt) || 0, ur = Date.parse(r.updatedAt) || 0;
    if(ur > ul || (ur === ul && r.deletedAt && !l.deletedAt)){ out[key] = Object.assign({}, r, { id:key }); changed = true }
  });
  return { items:out, changed };
}
function sameReviewState(a, b){
  if(!a || !b) return false;
  return a.stage === b.stage && a.repetitions === b.repetitions && a.intervalDays === b.intervalDays
    && a.easeFactor === b.easeFactor && a.lastReviewedAt === b.lastReviewedAt && a.nextReviewAt === b.nextReviewAt
    && a.lastRating === b.lastRating && a.lapseCount === b.lapseCount && a.updatedAt === b.updatedAt;
}
function studyMergeReview(localStates, localEvents, remoteStatesArr, remoteEventsArr){
  const byId = {}; (localEvents || []).forEach(e => { if(e && e.id) byId[e.id] = e }); let changed = false;
  (remoteEventsArr || []).forEach(e => { if(e && e.id && !byId[e.id]){ byId[e.id] = e; changed = true } });
  const events = Object.values(byId).sort((a,b) => (Date.parse(a.reviewedAt)||0) - (Date.parse(b.reviewedAt)||0) || String(a.id).localeCompare(String(b.id)));
  const states = Object.assign({}, localStates || {});
  (remoteStatesArr || []).forEach(rs => {
    if(!rs || !rs.questionRef) return;
    const ls = states[rs.questionRef];
    if(!ls){ states[rs.questionRef] = Object.assign({}, rs); changed = true; return }
    if((Date.parse(rs.updatedAt) || 0) > (Date.parse(ls.updatedAt) || 0)){ states[rs.questionRef] = Object.assign({}, rs); changed = true }
  });
  const byRef = {}; events.forEach(e => { (byRef[e.questionRef] = byRef[e.questionRef] || []).push(e) });
  Object.keys(byRef).forEach(ref => {
    const replayed = replayReviewEvents(byRef[ref]);
    if(replayed && !sameReviewState(states[ref], replayed)){ states[ref] = replayed; changed = true }
  });
  return { events, states, changed };
}
function studyMergeDaily(a, b){
  if(!a) return Object.assign({}, b);
  const m = Object.assign({}, (Date.parse(a.updatedAt) || 0) >= (Date.parse(b.updatedAt) || 0) ? a : b);
  const refs = Array.from(new Set([].concat(a.refs || [], b.refs || []))).sort();
  const rrefs = Array.from(new Set([].concat(a.reviewRefs || [], b.reviewRefs || []))).sort();
  m.refs = refs; m.reviewRefs = rrefs;
  m.reviewedCount = Math.max(a.reviewedCount || 0, b.reviewedCount || 0, rrefs.length);
  m.newQuestionCount = Math.max(a.newQuestionCount || 0, b.newQuestionCount || 0);
  m.practiceCount = Math.max(a.practiceCount || 0, b.practiceCount || 0);
  m.answerCount = Math.max(a.answerCount || 0, b.answerCount || 0);
  m.usedSeconds = Math.max(a.usedSeconds || 0, b.usedSeconds || 0);
  m.uniqueQuestionCount = Math.max(a.uniqueQuestionCount || 0, b.uniqueQuestionCount || 0, refs.length);
  m.completed = !!(a.completed || b.completed);
  m.completedAt = (Date.parse(a.completedAt) || 0) >= (Date.parse(b.completedAt) || 0) ? (a.completedAt || "") : (b.completedAt || "");
  m.updatedAt = String(a.updatedAt || "") >= String(b.updatedAt || "") ? a.updatedAt : b.updatedAt;
  return m;
}
function studyMergePlan(localPlan, remotePlan){
  if(!remotePlan) return localPlan;
  return (Date.parse(remotePlan.updatedAt) || 0) > (Date.parse(localPlan.updatedAt) || 0) ? Object.assign({}, remotePlan) : localPlan;
}

/* ========== 8. 首页 ========== */
ROUTES.home = function(){
  const st = bankStats();
  const snap = dailySnapshotWeb();
  const papers = DB.papers.slice().reverse();
  $view.innerHTML =
    '<div class="hero">' +
      '<h2>智阅题库 · 自动批改</h2>' +
      '<p>导入 JSON / CSV 题库 → 练习或模拟考试 → 自动批改 → 错题自动归档</p>' +
      '<div class="hs">' +
        '<div><b>' + st.papers + '</b><span>试卷</span></div>' +
        '<div><b>' + st.questions + '</b><span>题目</span></div>' +
        '<div><b>' + st.attempts + '</b><span>做题次数</span></div>' +
        '<div><b>' + (st.avg || 0) + '%</b><span>平均得分率</span></div>' +
        '<div><b>' + st.wrong + '</b><span>错题</span></div>' +
      '</div>' +
    '</div>' +
    '<div class="card pad" id="daily-home" style="margin-bottom:1rem">' +
      '<div class="between" style="margin-bottom:.6rem"><h3 style="margin:0;font-size:.98rem">🎯 今日学习 · ' + esc(snap.date) + '</h3>' +
        (snap.examDaysLeft !== null ? '<span class="badge ' + (snap.examDaysLeft >= 0 ? 'p' : 'bad') + '">' + (snap.examDaysLeft >= 0 ? '距考试 ' + snap.examDaysLeft + ' 天' : '考试已过') + '</span>' : '') + '</div>' +
      '<div class="stat-grid" style="margin-bottom:.6rem">' +
        '<div class="stat p"><div class="stat-v">' + Math.max(snap.record.uniqueQuestionCount || 0, snap.record.reviewedCount || 0) + '/' + snap.target + '</div><div class="stat-l">今日进度</div></div>' +
        '<div class="stat warn"><div class="stat-v">' + snap.dueRefs.length + '</div><div class="stat-l">待复习</div></div>' +
        '<div class="stat"><div class="stat-v">' + snap.newRefs.length + '</div><div class="stat-l">新题</div></div>' +
        '<div class="stat ok"><div class="stat-v">' + snap.streakDays + '</div><div class="stat-l">连续天数</div></div>' +
      '</div>' +
      '<div class="progress" style="margin-bottom:.7rem"><i style="width:' + Math.min(100, Math.round((Math.max(snap.record.uniqueQuestionCount || 0, snap.record.reviewedCount || 0) / Math.max(1, snap.target)) * 100)) + '%"></i></div>' +
      '<div class="btn-group">' +
        '<button class="btn p s" id="home-review"' + (snap.dueRefs.length ? '' : ' disabled') + '>▶ 开始今日复习' + (snap.dueRefs.length ? '（' + snap.dueRefs.length + '）' : '') + '</button>' +
        '<button class="btn s" id="home-new"' + ((snap.newRefs.length + snap.weakRefs.length) ? '' : ' disabled') + '>✨ 新题练习</button>' +
        '<button class="btn s g" id="home-random">🎲 随机 20 题</button>' +
        '<button class="btn s g" id="home-plan">⚙️ 学习计划</button>' +
      '</div>' +
    '</div>' +
    (snap.examPlanId ? '<div class="card pad" id="home-exam-card" style="margin-bottom:1rem;cursor:pointer"><div class="between"><h3 style="margin:0;font-size:.96rem">📅 备考：' + esc(snap.examPlanName) + ' · ' + esc(snap.examPhaseLabel) + '</h3><span class="badge ' + ((snap.examDaysLeft || 0) >= 0 ? 'p' : 'bad') + '">' + (snap.examDaysLeft > 0 ? '距考试 ' + snap.examDaysLeft + ' 天' : (snap.examDaysLeft === 0 ? '今天考试' : '已结束')) + '</span></div>' +
      '<div class="hint" style="margin-top:.4rem">今日任务 ' + (snap.dueRefs.length + snap.newRefs.length + snap.weakRefs.length) + ' 题（复习 ' + snap.dueRefs.length + ' / 薄弱 ' + snap.weakRefs.length + ' / 新题 ' + snap.newRefs.length + '）· 预计 ' + snap.estimatedMinutes + ' 分钟 · 目标 ' + (+snap.examTargetScore || 0) + ' 分</div></div>' : "") +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<div class="row" style="gap:.5rem;flex-wrap:wrap">' +
        '<button class="btn g s" id="btn-go-search">🔍 搜索整个题库</button>' +
        '<button class="btn g s" id="btn-go-fav">⭐ 收藏夹</button>' +
        '<button class="btn g s" id="btn-go-cols">📁 专题夹</button>' +
        '<button class="btn g s" id="btn-go-builder">🎯 专项练习</button>' +
        '<button class="btn g s" id="btn-go-smart">✨ 智能组卷</button>' +
        '<button class="btn g s" id="btn-go-importdoc">📄 文档导入</button>' +
        '<button class="btn g s" id="btn-go-report">📊 学习报告</button>' +
        '<button class="btn g s" id="btn-go-knowledge">📚 知识点</button>' +
        '<button class="btn g s" id="btn-go-exam">📅 备考计划</button>' +
        '<button class="btn g s" id="btn-go-backup">💾 完整备份</button>' +
        '<button class="btn g s" id="btn-go-check">🛠 数据检查</button>' +
      '</div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<div class="between" style="margin-bottom:.7rem">' +
        '<h3 style="margin:0;font-size:.98rem">📥 导入题目文件</h3>' +
        '<button class="btn s g" id="btn-fmt">格式说明</button>' +
      '</div>' +
      '<div class="drop" id="drop" role="button" tabindex="0">' +
        '<div class="di">📄</div><b>点击选择 / 拖拽文件到此处</b>' +
        '<span>支持 .json / .csv 批量导入；.pdf / .docx / .xlsx 自动进入「文档导入」校对向导</span>' +
      '</div>' +
      '<input type="file" id="file-in" accept=".json,.csv,.txt,.pdf,.docx,.xlsx,application/json,text/csv" multiple hidden>' +
      '<div class="btn-group" style="margin-top:.7rem">' +
        '<button class="btn s g" id="btn-paste">📋 粘贴文本导入</button>' +
        '<button class="btn s g" id="btn-demo">✨ 载入示例题库</button>' +
        '<button class="btn s g" id="btn-newpaper">✏️ 手动新建试卷</button>' +
        '<button class="btn s g" id="btn-backup-in">♻️ 恢复备份</button>' +
      '</div>' +
    '</div>' +
    '<div class="section-title"><span class="bar"></span>我的试卷 <span class="badge gray">' + DB.papers.length + '</span>' +
      '<span class="grow"></span>' +
      '<input class="input" id="q-search" placeholder="搜索试卷 / 题干 / 标签" style="max-width:15rem;padding:.4rem .7rem;font-size:.85rem">' +
    '</div>' +
    '<div id="paper-list"></div>';

  const renderList = (kw) => {
    const box = document.getElementById("paper-list");
    let list = papers;
    if(kw){
      const k = kw.toLowerCase();
      list = papers.filter(p => (p.title || "").toLowerCase().includes(k) ||
        (p.description || "").toLowerCase().includes(k) ||
        p.questions.some(q => String(q.question).toLowerCase().includes(k) || (q.tags||[]).some(t => t.toLowerCase().includes(k))));
    }
    if(!list.length){
      box.innerHTML = emptyBox("📚", kw ? "没有匹配的试卷" : "题库还是空的",
        kw ? "换个关键词试试" : '导入 JSON / CSV 文件，或点「载入示例题库」先体验一下',
        kw ? "" : '<button class="btn p" id="eb-demo">载入示例题库</button>');
      const b = document.getElementById("eb-demo");
      if(b) b.onclick = loadDemo;
      return;
    }
    box.innerHTML = '<div class="grid g2">' + list.map(p => {
      const total = sum(p.questions.map(q => q.score));
      return '<div class="paper-card" data-id="' + p.id + '">' +
        '<div class="between"><h4>' + esc(p.title) + '</h4><span class="badge gray nowrap">⏱ ' + (p.duration || 60) + ' 分钟</span></div>' +
        '<div class="paper-meta">' + typeBadges(p.questions) + '</div>' +
        '<div class="row" style="gap:.4rem;flex-wrap:wrap"><span class="tag">共 ' + p.questions.length + ' 题</span><span class="tag">满分 ' + total + ' 分</span>' +
          (p.source ? '<span class="tag">来源 ' + esc(p.source) + '</span>' : "") + '</div>' +
        (p.description ? '<div class="muted small ellipsis">' + esc(p.description) + '</div>' : "") +
        '<div class="btn-group" style="margin-top:.15rem">' +
          '<button class="btn p s" data-act="practice">✏️ 练习模式</button>' +
          '<button class="btn s" data-act="exam">📝 考试模式</button>' +
          '<button class="btn g s" data-act="detail">详情</button>' +
          '<button class="btn g s" data-act="more">⋯</button>' +
        '</div>' +
      '</div>';
    }).join("") + '</div>';
    box.querySelectorAll(".paper-card").forEach(card => {
      const id = card.dataset.id;
      card.querySelectorAll("[data-act]").forEach(b => {
        b.onclick = (e) => {
          e.stopPropagation();
          const act = b.dataset.act;
          if(act === "practice") go("setup", { id:id, mode:"practice" });
          else if(act === "exam") go("setup", { id:id, mode:"exam" });
          else if(act === "detail") go("detail", { id:id });
          else if(act === "more") paperMore(id);
        };
      });
      card.onclick = () => go("detail", { id:id });
    });
  };
  renderList("");
  const sInput = document.getElementById("q-search");
  sInput.oninput = () => renderList(sInput.value.trim());
  document.getElementById("home-review").onclick = () => startReviewWeb(snap.dueRefs, "今日复习");
  document.getElementById("home-new").onclick = () => startDailyNewWeb();
  document.getElementById("home-random").onclick = () => startRandomPracticeWeb();
  document.getElementById("home-plan").onclick = () => go("plan");
  document.getElementById("btn-go-search").onclick = () => go("search");
  document.getElementById("btn-go-fav").onclick = () => go("search", { fav:"1" });
  document.getElementById("btn-go-cols").onclick = () => go("collections");
  document.getElementById("btn-go-builder").onclick = () => go("builder");
  document.getElementById("btn-go-smart").onclick = () => go("smart");
  document.getElementById("btn-go-importdoc").onclick = () => go("importdoc");
  document.getElementById("btn-go-report").onclick = () => go("report");
  document.getElementById("btn-go-knowledge").onclick = () => go("knowledge");
  document.getElementById("btn-go-exam").onclick = () => go("exams");
  document.getElementById("btn-go-backup").onclick = () => go("backup");
  document.getElementById("btn-go-check").onclick = () => go("check");
  const homeExamCard = document.getElementById("home-exam-card");
  if(homeExamCard) homeExamCard.onclick = () => go("exams");

  const $drop = document.getElementById("drop"), $file = document.getElementById("file-in");
  $drop.onclick = () => $file.click();
  $drop.onkeydown = e => { if(e.key === "Enter" || e.key === " "){ e.preventDefault(); $file.click() } };
  $file.onchange = () => { handleFiles(Array.from($file.files)); $file.value = "" };
  ["dragenter","dragover"].forEach(ev => $drop.addEventListener(ev, e => { e.preventDefault(); $drop.classList.add("on") }));
  ["dragleave","drop"].forEach(ev => $drop.addEventListener(ev, e => { e.preventDefault(); $drop.classList.remove("on") }));
  $drop.addEventListener("drop", e => { handleFiles(Array.from(e.dataTransfer.files || [])) });
  document.getElementById("btn-fmt").onclick = showFormatHelp;
  document.getElementById("btn-paste").onclick = pasteImport;
  document.getElementById("btn-demo").onclick = loadDemo;
  document.getElementById("btn-newpaper").onclick = () => paperEditor(null);
  document.getElementById("btn-backup-in").onclick = restoreBackup;
};

async function handleFiles(files){
  if(!files || !files.length) return;
  const docs = files.filter(f => /\.(pdf|docx|xlsx)$/i.test(f.name || ""));
  if(docs.length){
    const f = docs[0];
    docResetWeb(); DOC_UI.fileName = f.name; DOC_UI.bytes = new Uint8Array(await f.arrayBuffer()); DOC_UI.title = f.name.replace(/\.[^.]+$/, "");
    go("importdoc"); setTimeout(() => { docParseFileWeb(); }, 40);
    if(docs.length < files.length) toast("一次处理一个文档文件，已选择：" + f.name, "warn");
    return;
  }
  const all = [];
  for(const f of files){
    try{
      const { text, enc } = await readTextFile(f);
      const r = importFromText(text, f.name);
      if(r.error) all.push({ name:f.name, error:r.error });
      else all.push({ name:f.name, enc, format:r.format, parsed:r });
    }catch(e){ all.push({ name:f.name, error:"读取失败：" + e.message }) }
  }
  showImportPreview(all);
}
function showImportPreview(items){
  const okItems = items.filter(x => x.parsed);
  const badItems = items.filter(x => x.error);
  if(!okItems.length){
    modal({ title:"导入失败", body:'<div class="alert bad"><span class="ai">⚠️</span><div>' +
      badItems.map(b => esc(b.name) + "：" + esc(b.error)).join("<br>") + '</div></div>' +
      '<p class="small muted">请对照「格式说明」检查文件内容。</p>',
      footer:'<button class="btn g" data-close>关闭</button><button class="btn p" id="mf">查看格式说明</button>',
      onMount(r,c){ r.querySelector("#mf").onclick = () => { c(); showFormatHelp() } } });
    return;
  }
  const built = [];
  okItems.forEach(it => { const b = buildPapers(it.parsed); built.push({ file:it.name || it.file || "导入内容", format:it.format || "json", enc:it.enc || "utf-8", papers:b, warns:it.parsed.warnings || [] }) });
  const totalPapers = built.reduce((n,b) => n + b.papers.length, 0);
  const totalQs = built.reduce((n,b) => n + b.papers.reduce((m,p) => m + p.questions.length, 0), 0);
  const allWarns = built.flatMap(b => b.warns);
  modal({
    title:"确认导入", wide:true,
    body:
      '<div class="alert ok"><span class="ai">✅</span><div>共识别 <b>' + totalPapers + '</b> 套试卷、<b>' + totalQs + '</b> 道题目，准备就绪。</div></div>' +
      built.map(b =>
        '<div class="card" style="margin-bottom:.7rem"><div class="card-h"><h3>📄 ' + esc(b.file) + '</h3>' +
        '<span class="badge gray">' + esc(b.format) + " · " + esc(b.enc) + '</span></div><div class="card-b">' +
        b.papers.map((p,i) =>
          '<div class="li" style="padding:.5rem 0"><div class="li-main"><div class="li-t">' + esc(p.title) + '</div>' +
          '<div class="li-s">' + p.questions.length + ' 题 · 满分 ' + sum(p.questions.map(q=>q.score)) + ' 分 · ' + (p.duration||60) + ' 分钟</div>' +
          '<div style="margin-top:.3rem">' + typeBadges(p.questions) + '</div></div>' +
          '<div class="li-act"><label class="check-row tiny" style="padding:0"><input type="checkbox" checked data-pi="' + b.file + "#" + i + '"> 导入</label></div></div>'
        ).join("") +
        '</div></div>'
      ).join("") +
      (allWarns.length ? '<details class="alert warn" style="display:block"><summary style="cursor:pointer"><span class="ai">⚠️</span> ' + allWarns.length + ' 条提示（点击展开）</summary>' +
        '<div style="margin-top:.5rem;max-height:11rem;overflow:auto">' + allWarns.slice(0,60).map(w => "· " + esc(w)).join("<br>") +
        (allWarns.length > 60 ? "<br>…" : "") + '</div></details>' : "") +
      '<label class="check-row" style="margin-top:.7rem"><input type="checkbox" id="merge-same"> 同名试卷合并到已有试卷（默认新建）</label>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="do-import">确认导入 ' + totalQs + ' 题</button>',
    onMount(root, close){
      root.querySelector("#do-import").onclick = () => {
        const merge = root.querySelector("#merge-same").checked;
        let added = 0, merged = 0;
        root.querySelectorAll("[data-pi]").forEach(cb => {
          if(!cb.checked) return;
          const rawPi = String(cb.dataset.pi);
          const cutAt = rawPi.lastIndexOf("#");
          const f = cutAt < 0 ? rawPi : rawPi.slice(0, cutAt);
          const i = cutAt < 0 ? 0 : +rawPi.slice(cutAt + 1);
          const b = built.find(x => x.file === f);
          const p = b && b.papers[+i];
          if(!p) return;
          if(merge){
            const ex = DB.papers.find(x => x.title === p.title);
            if(ex){
              const ids = new Set(ex.questions.map(q => q.id + "|" + q.question));
              p.questions.forEach(q => { if(!ids.has(q.id + "|" + q.question)) ex.questions.push(q) });
              ex.totalScore = sum(ex.questions.map(q => q.score));
              merged++; return;
            }
          }
          DB.papers.push(p); added++;
        });
        saveDB(true);
        close();
        if(!added && !merged){ toast("没有导入任何试卷（请确认已勾选要导入的试卷）","warn",3200); go("home"); return }
        toast((added ? "新增 " + added + " 套试卷" : "") + (merged ? (added ? "，" : "") + "合并 " + merged + " 套" : "") + "，导入成功", "ok");
        go("home");
      };
    }
  });
}
function pasteImport(){
  modal({
    title:"粘贴文本导入", wide:true,
    body:'<div class="field"><label class="label">把 JSON 或 CSV 内容直接粘贴进来</label>' +
      '<textarea class="textarea" id="pv" style="min-height:14rem;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:.82rem" placeholder="在这里粘贴 JSON 或 CSV 内容…"></textarea>' +
      '<div class="hint">自动识别 JSON / CSV 格式，无需指定文件名。JSON 示例：<span class="mono">[{"type":"single","question":"1+1=?","options":["1","2"],"answer":"B"}]</span></div></div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="ok">解析并导入</button>',
    onMount(root, close){
      root.querySelector("#ok").onclick = () => {
        const t = root.querySelector("#pv").value;
        if(!t.trim()){ toast("内容为空","warn"); return }
        const r = importFromText(t, "");
        if(r.error){ toast(r.error, "bad", 3200); return }
        close();
        showImportPreview([{ file:"粘贴内容.txt", format:r.format, enc:"utf-8", parsed:r }]);
      };
    }
  });
}
function loadDemo(){
  const r = importFromText(JSON.stringify(DEMO_BANK), "demo.json");
  if(r.error){ toast(r.error, "bad"); return }
  const ps = buildPapers(r);
  ps.forEach(p => DB.papers.push(p));
  saveDB(true);
  toast("已载入示例题库（" + ps.length + " 套试卷）", "ok");
  go("home");
}
function showFormatHelp(){
  modal({
    title:"题目文件格式说明", wide:true,
    body:
      '<div class="alert pr"><span class="ai">💡</span><div>本规范已存入 AI 记忆。以后把题目（截图 / 文本 / Word / Excel）发给 AI，说一句「按自动批改网页的格式转换」即可。</div></div>' +
      '<h4 style="margin:.4rem 0">① JSON（推荐，支持多套试卷）</h4>' +
      '<pre class="mono" style="background:var(--surface2);padding:.7rem;border-radius:8px;overflow:auto;font-size:.76rem;line-height:1.6">' + [
        '{',
        '  "papers": [{',
        '    "title": "第一章测验",',
        '    "duration": 45,',
        '    "questions": [',
        '      { "id":"q1", "type":"single", "question":"题干",',
        '        "options":["A项","B项","C项","D项"], "answer":"C",',
        '        "score":5, "explanation":"解析", "tags":["第一章"] },',
        '      { "type":"multi", "question":"…", "options":["…"], "answer":"ABD" },',
        '      { "type":"judge", "question":"…", "answer":"true" },',
        '      { "type":"fill", "question":"… ___ …", "answer":"答案1|可接受答案2" },',
        '      { "type":"short_answer", "question":"…", "answer":"关键词1|关键词2" }',
        '    ]',
        '  }]',
        '}'
      ].join("<br>") + '</pre>' +
      '<p class="small muted">顶层直接写题目数组 <span class="mono">[ {…}, {…} ]</span> 也可以，会自动命名为「未命名试卷」。</p>' +
      '<h4 style="margin:.8rem 0 .4rem">② 题型 type</h4>' +
      '<table class="tbl"><tr><th>值</th><th>含义</th><th>answer 写法</th></tr>' +
      '<tr><td class="mono">single</td><td>单选题</td><td class="mono">"C"</td></tr>' +
      '<tr><td class="mono">multi</td><td>多选题</td><td class="mono">"ABD"</td></tr>' +
      '<tr><td class="mono">judge</td><td>判断题</td><td class="mono">true / false（也接受 对错、√×、T/F、A/B）</td></tr>' +
      '<tr><td class="mono">fill</td><td>填空题</td><td class="mono">单空 "答案"；多接受答案用 | 分隔；多空用 || 分隔</td></tr>' +
      '<tr><td class="mono">short_answer</td><td>简答题</td><td class="mono">关键词，用 | 或 、 或 ; 分隔，按命中率给分</td></tr></table>' +
      '<h4 style="margin:.8rem 0 .4rem">③ CSV 表头</h4>' +
      '<pre class="mono" style="background:var(--surface2);padding:.7rem;border-radius:8px;overflow:auto;font-size:.76rem;line-height:1.6">' + [
        'paper,paper_title,duration,id,type,question,options,answer,score,explanation,tags',
        'p1,第一章测验,45,q1,single,题干？,选项1;选项2;选项3;选项4,C,5,解析,第一章',
        'p1,第一章测验,45,q2,judge,判断题干,,true,4,正确,第一章'
      ].join("<br>") + '</pre>' +
      '<p class="small muted">options 与 tags 用分号 <span class="mono">;</span> 分隔；paper 列用于把一张表拆成多套试卷；中文表头（试卷/题型/题干/选项/答案/分值/解析/标签）同样支持；UTF-8 与 GBK 自动识别。</p>' +
      '<h4 style="margin:.8rem 0 .4rem">④ 导入容错</h4>' +
      '<p class="small muted">题型可写「单选题 / 多选题 / 判断题 / 填空题 / 简答题」或数字 1-5；答案字段可叫 correct / key / 正确答案；选项可带 "A." "A、" "(A)" 前缀；选项也可写成 <span class="mono">{"A":"…","B":"…"}</span> 对象。</p>',
    footer:'<button class="btn g" data-close>知道了</button><button class="btn p" id="dl-tpl">下载模板文件</button>',
    onMount(root, close){
      root.querySelector("#dl-tpl").onclick = () => {
        download("题目模板.json", JSON.stringify({ papers:[{ title:"我的试卷", duration:45, questions:[
          { id:"q1", type:"single", question:"示例单选题？", options:["选项A","选项B","选项C","选项D"], answer:"A", score:5, explanation:"解析", tags:["第一章"] },
          { id:"q2", type:"multi", question:"示例多选题？", options:["选项A","选项B","选项C","选项D"], answer:"ABD", score:6, explanation:"解析", tags:["第一章"] },
          { id:"q3", type:"judge", question:"示例判断题。", answer:"true", score:4, explanation:"解析", tags:["第一章"] },
          { id:"q4", type:"fill", question:"示例填空题 ___ 。", answer:"答案1|可接受答案2", score:4, explanation:"解析", tags:["第一章"] },
          { id:"q5", type:"short_answer", question:"示例简答题？", answer:"关键词1|关键词2|关键词3", score:10, explanation:"解析", tags:["第一章"] }
        ]}] }, null, 2), "application/json");
        download("题目模板.csv", "\uFEFF" + [
          'paper,paper_title,duration,id,type,question,options,answer,score,explanation,tags',
          'p1,我的试卷,45,q1,single,示例单选题？,选项A;选项B;选项C;选项D,A,5,解析,第一章',
          'p1,我的试卷,45,q2,multi,示例多选题？,选项A;选项B;选项C;选项D,ABD,6,解析,第一章',
          'p1,我的试卷,45,q3,judge,示例判断题。,,true,4,解析,第一章',
          'p1,我的试卷,45,q4,fill,示例填空题 ___ 。,,答案1|可接受答案2,4,解析,第一章',
          'p1,我的试卷,45,q5,short_answer,示例简答题？,,关键词1|可接受答案2|关键词3,10,解析,第一章'
        ].join("\r\n") + "\r\n", "text/csv");
        toast("模板已下载（JSON + CSV）", "ok");
      };
    }
  });
}
function restoreBackup(){
  const inp = document.createElement("input");
  inp.type = "file"; inp.accept = ".json,application/json";
  inp.onchange = async () => {
    const f = inp.files[0]; if(!f) return;
    try{
      const { text } = await readTextFile(f);
      const data = JSON.parse(text);
      if(!data || typeof data !== "object") throw new Error("格式不正确");
      const ok = await confirmBox({ title:"恢复备份", text:"将用备份文件覆盖当前的试卷、错题集与历史记录，确定继续？", okText:"覆盖恢复", danger:true });
      if(!ok) return;
      const backup = clone(DB);
      DB = mergeDeep(defaultDB(), data);
      DB.settings = mergeDeep(clone(DEFAULT_SETTINGS), data.settings || {});
      saveDB(true); applyTheme();
      toast("备份恢复完成", "ok");
      go("home");
      if(confirm("恢复完成。若数据异常可点确定回滚到恢复前的状态。") === false){ DB = backup; saveDB(true); applyTheme(); go("home") }
    }catch(e){ toast("恢复失败：" + e.message, "bad", 3200) }
  };
  inp.click();
}
function exportPaper(p, fmt){
  if(fmt === "csv"){
    const head = ["paper","paper_title","duration","id","type","question","options","answer","score","explanation","tags"];
    const cell = v => { const s = String(v ?? ""); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g,'""') + '"' : s };
    const lines = [head.join(",")];
    p.questions.forEach(q => lines.push([p.id, p.title, p.duration || 60, q.id, q.type, q.question,
      (q.options || []).join(";"), q.answer, q.score, q.explanation || "", (q.tags || []).join(";")].map(cell).join(",")));
    download(safeName(p.title) + ".csv", "\uFEFF" + lines.join("\r\n"), "text/csv");
  } else {
    download(safeName(p.title) + ".json", JSON.stringify({ papers:[{ title:p.title, duration:p.duration, totalScore:p.totalScore, description:p.description, questions:p.questions }] }, null, 2), "application/json");
  }
  toast("已导出「" + p.title + "」", "ok");
}
function safeName(s){ return String(s || "export").replace(/[\\/:*?"<>|]/g,"_").slice(0,60) }
async function paperMore(id){
  const p = findPaper(id); if(!p) return;
  const act = await new Promise(res => {
    modal({
      title:"试卷操作",
      body:'<div class="col" style="gap:.4rem">' +
        '<button class="btn b g" data-a="rename">✏️ 重命名 / 修改时长</button>' +
        '<button class="btn b g" data-a="exj">⬇️ 导出为 JSON</button>' +
        '<button class="btn b g" data-a="exc">⬇️ 导出为 CSV</button>' +
        '<button class="btn b g" data-a="dup">📑 复制一份</button>' +
        '<button class="btn b g" data-a="wrong">📕 用本卷错题组卷练习</button>' +
        '<button class="btn b d" data-a="del">🗑️ 删除试卷</button>' +
      '</div>',
      onMount(root, close){ root.querySelectorAll("[data-a]").forEach(b => b.onclick = () => { close(); res(b.dataset.a) }) }
    });
  });
  if(!act) return;
  if(act === "rename"){
    const t = await promptBox({ title:"重命名试卷", label:"试卷名称", value:p.title });
    if(t === null) return;
    p.title = t || p.title;
    const d = await promptBox({ title:"考试时长", label:"分钟数", value:String(p.duration || 60) });
    if(d !== null) p.duration = clamp(toNum(d, 60), 1, 600);
    saveDB(true); toast("已保存", "ok"); go(CUR.route, CUR.params);
  } else if(act === "exj") exportPaper(p, "json");
  else if(act === "exc") exportPaper(p, "csv");
  else if(act === "dup"){
    const c = clone(p); c.id = uid("paper"); c.title = p.title + "（副本）"; c.createdAt = now();
    DB.papers.push(c); saveDB(true); toast("已复制", "ok"); go("home");
  } else if(act === "wrong"){
    const items = DB.wrong.filter(w => w.paperId === p.id);
    if(!items.length){ toast("本卷还没有错题", "warn"); return }
    startFromWrong(items, "practice", p.title + " · 错题重做");
  } else if(act === "del"){
    const ok = await confirmBox({ title:"删除试卷", text:'确定删除「' + p.title + "」及其 " + p.questions.length + " 道题目？此操作不可撤销。", okText:"删除", danger:true });
    if(!ok) return;
    DB.papers = DB.papers.filter(x => x.id !== id);
    saveDB(true); toast("已删除", "ok"); go("home");
  }
}

/* ========== 9. 试卷详情 ========== */
ROUTES.detail = function(params){
  const p = findPaper(params.id);
  if(!p){ $view.innerHTML = emptyBox("🔍","试卷不存在","可能已被删除",'<button class="btn p" onclick="go(\'home\')">返回题库</button>'); return }
  const total = sum(p.questions.map(q => q.score));
  const recs = (DB.records || []).filter(r => r.paperId === p.id).slice(-5).reverse();
  const tags = uniq(p.questions.flatMap(q => q.tags || []));
  const tabBase = location.href.split("#")[0];
  $view.innerHTML =
    '<div class="row" style="margin-bottom:.8rem"><button class="btn s g" data-back>← 返回</button>' +
      '<span class="grow"></span>' +
      '<a class="btn s g" target="_blank" rel="noopener" href="' + esc(tabBase + "#/detail?id=" + encodeURIComponent(p.id)) + '">↗ 新标签页</a>' +
      '<button class="btn s g" data-act="more">⋯ 更多操作</button></div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<h2 style="margin:0 0 .35rem;font-size:1.15rem">' + esc(p.title) + '</h2>' +
      (p.description ? '<p class="muted small" style="margin:0 0 .6rem">' + esc(p.description) + '</p>' : "") +
      '<div class="paper-meta" style="margin-bottom:.7rem">' + typeBadges(p.questions) +
        '<span class="tag">共 ' + p.questions.length + ' 题</span><span class="tag">满分 ' + total + ' 分</span>' +
        '<span class="tag">建议 ' + (p.duration || 60) + ' 分钟</span></div>' +
      (tags.length ? '<div class="pill-row" style="margin-bottom:.8rem">' + tags.map(t => '<span class="tag">' + esc(t) + '</span>').join("") + '</div>' : "") +
      '<div class="btn-group"><button class="btn p" data-act="practice">✏️ 开始练习</button>' +
      '<button class="btn" data-act="exam">📝 开始考试</button>' +
      '<button class="btn g" data-act="addq">➕ 添加题目</button>' +
      '<button class="btn g" data-act="pasteq">📋 批量粘贴题目</button></div>' +
    '</div>' +
    (recs.length ? '<div class="card" style="margin-bottom:1rem"><div class="card-h"><h3>📊 最近成绩</h3></div><div class="list">' +
      recs.map(r => '<div class="li"><div class="li-main"><div class="li-t">' +
        (r.mode === "exam" ? "📝 考试" : "✏️ 练习") + " · " + round1(r.gotScore) + " / " + r.fullScore + " 分</div>" +
        '<div class="li-s">' + fmtDateShort(r.endTime) + " · 用时 " + fmtDurCn(r.usedSec || 0) + (r.pending ? " · 有待批阅" : "") + '</div></div>' +
        '<div class="li-act"><button class="btn s g" data-rec="' + r.id + '">查看报告</button></div></div>').join("") +
      '</div></div>' : "") +
    '<div class="card"><div class="card-h"><h3>📃 题目列表</h3><span class="badge gray">' + p.questions.length + ' 题</span></div>' +
      '<div class="list" style="max-height:32rem;overflow:auto">' +
      p.questions.map((q,i) => '<div class="li"><div class="li-main"><div class="li-t clamp2"><span class="dim">' + (i+1) + '.</span> ' + rich(q.question) + '</div>' +
        '<div class="li-s">' + (q.options && q.options.length ? plain(q.options.join(" | "), 80) + " · " : "") +
        '答案 ' + esc(displayAnswer(q)).slice(0,40) + ' · ' + q.score + ' 分</div></div>' +
        '<div class="li-act"><span class="badge ' + q.type + '">' + typeName(q.type) + '</span>' +
        '<a class="btn-icon" target="_blank" rel="noopener" href="' + esc(tabBase + "#/qdetail?ref=" + encodeURIComponent(qref(p.id, q.id || ""))) + '" title="在新标签页打开">↗</a>' +
        '<button class="btn-icon" data-edit="' + i + '" title="编辑">✎</button>' +
        '<button class="btn-icon" data-del="' + i + '" title="删除">🗑</button></div></div>').join("") +
      '</div></div>';
  $view.querySelector("[data-back]").onclick = () => go("home");
  $view.querySelectorAll("[data-act]").forEach(b => b.onclick = () => {
    const a = b.dataset.act;
    if(a === "practice") go("setup", { id:p.id, mode:"practice" });
    else if(a === "exam") go("setup", { id:p.id, mode:"exam" });
    else if(a === "more") paperMore(p.id);
    else if(a === "addq") questionEditor(p, -1);
    else if(a === "pasteq") batchPasteQuestions(p);
  });
  $view.querySelectorAll("[data-rec]").forEach(b => b.onclick = () => go("result", { id:b.dataset.rec }));
  $view.querySelectorAll("[data-edit]").forEach(b => b.onclick = () => questionEditor(p, +b.dataset.edit));
  $view.querySelectorAll("[data-del]").forEach(b => b.onclick = async () => {
    const i = +b.dataset.del;
    const ok = await confirmBox({ title:"删除题目", text:"确定删除第 " + (i+1) + " 题？", okText:"删除", danger:true });
    if(!ok) return;
    p.questions.splice(i,1); p.totalScore = sum(p.questions.map(q=>q.score));
    saveDB(true); toast("已删除","ok"); go("detail",{id:p.id});
  });
};

/* ========== 10. 开考前配置 ========== */
ROUTES.setup = function(params){
  const p = findPaper(params.id);
  if(!p){ go("home"); return }
  let mode = params.mode || "practice";
  const tags = uniq(p.questions.flatMap(q => q.tags || []));
  const types = typeCount(p.questions);
  const st = {
    scope:"all", count:p.questions.length, selTags:[], selTypes:[],
    duration:p.duration || cfg("exam.duration") || 60
  };
  const $v = $view;
  $v.innerHTML =
    '<div class="row" style="margin-bottom:.8rem"><button class="btn s g" data-back>← 返回</button>' +
    '<b style="font-size:.95rem" class="grow ellipsis">' + esc(p.title) + '</b></div>' +
    '<div class="section-title"><span class="bar"></span>选择模式</div>' +
    '<div class="grid g2" id="mode-cards">' +
      '<button class="mode-card" data-m="practice"><div class="mi">✏️</div><b>练习模式</b>' +
      '<span>边做边判分，即时显示对错与解析，错题自动归档。适合日常刷题、查漏补缺。</span></button>' +
      '<button class="mode-card" data-m="exam"><div class="mi">📝</div><b>考试模式</b>' +
      '<span>倒计时 + 交卷后统一批改，含题号导航、标记、切屏检测、防复制、断点续考等考场功能。</span></button>' +
    '</div>' +
    '<div class="section-title"><span class="bar"></span>组卷设置</div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<div class="field"><label class="label">题目范围</label>' +
        '<div class="seg" id="scope-seg">' +
          '<button data-s="all" class="on">全部题目</button>' +
          '<button data-s="random">随机抽题</button>' +
          (tags.length ? '<button data-s="tag">按标签</button>' : "") +
          '<button data-s="type">按题型</button>' +
        '</div></div>' +
      '<div class="field hidden" id="f-count"><label class="label">抽取题数：<b id="cv">' + st.count + '</b> 题</label>' +
        '<input type="range" id="cnt" min="1" max="' + p.questions.length + '" value="' + Math.min(20,p.questions.length) + '" style="width:100%"></div>' +
      (tags.length ? '<div class="field hidden" id="f-tag"><label class="label">选择标签（可多选）</label><div class="filters" id="tag-box">' +
        tags.map(t => '<span class="chip" data-t="' + esc(t) + '">' + esc(t) + '</span>').join("") + '</div></div>' : "") +
      '<div class="field hidden" id="f-type"><label class="label">选择题型（可多选）</label><div class="filters" id="type-box">' +
        types.map(t => '<span class="chip" data-y="' + t.type + '">' + typeName(t.type) + " " + t.n + '</span>').join("") + '</div></div>' +
      '<div class="alert info" id="preview-box" style="margin:.4rem 0 0"><span class="ai">ℹ️</span><div>本次将作答 <b>' + p.questions.length + '</b> 题，满分 <b>' + sum(p.questions.map(q=>q.score)) + '</b> 分</div></div>' +
    '</div>' +
    '<div id="mode-opts"></div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<div class="between"><b style="font-size:.92rem">⚙️ 更多批改与防作弊规则</b>' +
      '<button class="btn s g" data-settings>打开设置</button></div>' +
      '<div class="hint" id="opt-summary" style="margin-top:.4rem"></div>' +
    '</div>' +
    '<div style="position:sticky;bottom:0;background:var(--bg);padding:.7rem 0;margin:0 -.2rem">' +
      '<button class="btn p l b" id="start">开始作答 →</button></div>';

  const $ = s => $v.querySelector(s);
  $("[data-back]").onclick = () => go("detail", { id:p.id });
  $("[data-settings]").onclick = () => go("settings");

  function paintMode(){
    $v.querySelectorAll(".mode-card").forEach(c => c.classList.toggle("on", c.dataset.m === mode));
    const isExam = mode === "exam";
    $("#mode-opts").innerHTML =
      '<div class="section-title"><span class="bar"></span>' + (isExam ? "考试设置" : "练习设置") + '</div>' +
      '<div class="card pad" style="margin-bottom:1rem">' +
      (isExam
        ? '<div class="field"><label class="label">考试时长（分钟）</label>' +
          '<div class="row"><input class="input" type="number" id="dur" min="1" max="600" value="' + st.duration + '" style="max-width:8rem">' +
          '<div class="seg" id="dur-quick"><button data-d="15">15</button><button data-d="30">30</button><button data-d="45">45</button><button data-d="60">60</button><button data-d="90">90</button><button data-d="120">120</button></div></div>' +
          '<div class="hint">倒计时归零自动交卷；剩余 ' + cfg("exam.warnMinutes") + ' 分钟开始变色提醒。</div></div>' +
          '<div class="switch-row"><div class="sw-txt"><b>题目乱序</b><span>每次考试打乱题目顺序</span></div>' + sw("exam.shuffleQuestions") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>选项乱序</b><span>打乱 A/B/C/D 顺序（防作弊）</span></div>' + sw("exam.shuffleOptions") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>切屏检测</b><span>离开页面即记录并提醒，上限 ' + cfg("exam.tabSwitchLimit") + ' 次</span></div>' + sw("exam.detectSwitch") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>禁止复制 / 右键</b><span>考试期间禁用复制、粘贴、右键与文本选择</span></div>' + sw("exam.disableCopy") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>断点续考</b><span>刷新或误关页面后可恢复答题进度与剩余时间</span></div>' + sw("exam.resumeEnabled") + '</div>'
        : '<div class="switch-row"><div class="sw-txt"><b>即时判分</b><span>选完立即显示对错与解析（关闭则交卷后统一批改）</span></div>' + sw("practice.instantFeedback") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>自动收录错题</b><span>答错的题自动进入错题集</span></div>' + sw("wrong.autoCollect") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>题目乱序</b><span>打乱练习顺序</span></div>' + sw("practice.shuffleQuestions") + '</div>' +
          '<div class="switch-row"><div class="sw-txt"><b>选项乱序</b><span>打乱选项顺序</span></div>' + sw("practice.shuffleOptions") + '</div>' +
          '<div class="field" style="margin-top:.6rem"><label class="label">页面布局</label>' +
          '<div class="seg" id="lay-seg"><button data-l="all"' + (cfg("practice.layout")==="all"?" class=\"on\"":"") + '>整卷模式（一屏多题）</button>' +
          '<button data-l="single"' + (cfg("practice.layout")==="single"?" class=\"on\"":"") + '>单题模式（一屏一题）</button></div></div>') +
      '</div>';
    bindSwitches($("#mode-opts"));
    if(isExam){
      const d = $("#dur");
      d.oninput = () => { st.duration = clamp(toNum(d.value, 60), 1, 600) };
      $("#dur-quick").querySelectorAll("[data-d]").forEach(b => b.onclick = () => { st.duration = +b.dataset.d; d.value = b.dataset.d });
      if(!$("#mode-opts [data-k=\"exam.detectSwitch\"]")){
        /* 兼容：切屏检测开关默认开启，写入设置 */
        if(cfg("exam.detectSwitch") === undefined) setCfg("exam.detectSwitch", true);
      }
    } else {
      $("#lay-seg").querySelectorAll("[data-l]").forEach(b => b.onclick = () => {
        $("#lay-seg").querySelectorAll("[data-l]").forEach(x => x.classList.remove("on"));
        b.classList.add("on"); setCfg("practice.layout", b.dataset.l);
      });
    }
    paintSummary();
  }
  function sw(path){
    const on = !!cfg(path);
    return '<label class="switch"><input type="checkbox" data-k="' + path + '"' + (on ? " checked" : "") + '><span class="sl"></span></label>';
  }
  function bindSwitches(root){
    root.querySelectorAll("[data-k]").forEach(inp => {
      inp.onchange = () => { setCfg(inp.dataset.k, inp.checked); paintSummary(); if(inp.dataset.k.startsWith("exam.")) paintMode() };
    });
  }
  function paintSummary(){
    const g = S().grading, e = S().exam, pr = S().practice;
    const bits = [
      "填空：" + (g.fillIgnoreCase ? "忽略大小写 " : "") + (g.fillIgnoreSpace ? "忽略空格 " : "") + (g.fillPartialScore ? "部分给分" : "全对才给分"),
      "多选：" + (g.multiPartialScore ? "漏选得半分" : "漏选不得分"),
      "简答：" + (g.shortMode === "manual" ? "人工批阅" : "关键词自动批改（" + (g.shortGiveMode === "threshold" ? "达标" + g.shortPassRatio + "%给满分" : "按命中率给分") + "）"),
      mode === "exam"
        ? "考场：切屏" + (cfg("exam.detectSwitch") ? ("记录，上限 " + e.tabSwitchLimit + " 次后" + (e.tabSwitchAction === "force" ? "强制交卷" : "仅提醒")) : "关闭") + (e.disableCopy ? "，禁复制" : "") + (e.resumeEnabled ? "，支持续考" : "")
        : "练习：" + (pr.instantFeedback ? "即时判分" : "统一批改") + (S().wrong.autoCollect ? "，错题自动收录" : "，错题手动收录")
    ];
    $("#opt-summary").innerHTML = bits.join("<br>");
  }
  $v.querySelectorAll(".mode-card").forEach(c => c.onclick = () => { mode = c.dataset.m; paintMode() });
  $("#scope-seg").querySelectorAll("[data-s]").forEach(b => b.onclick = () => {
    st.scope = b.dataset.s;
    $("#scope-seg").querySelectorAll("[data-s]").forEach(x => x.classList.toggle("on", x === b));
    $("#f-count").classList.toggle("hidden", b.dataset.s !== "random");
    if($("#f-tag")) $("#f-tag").classList.toggle("hidden", b.dataset.s !== "tag");
    $("#f-type").classList.toggle("hidden", b.dataset.s !== "type");
    if(b.dataset.s === "random"){ const c = $("#cnt"); st.count = +c.value }
    preview();
  });
  const cnt = $("#cnt");
  if(cnt) cnt.oninput = () => { st.count = +cnt.value; $("#cv").textContent = st.count; preview() };
  if($("#tag-box")) $("#tag-box").querySelectorAll("[data-t]").forEach(c => c.onclick = () => {
    c.classList.toggle("on");
    const t = c.dataset.t;
    st.selTags = c.classList.contains("on") ? st.selTags.concat([t]) : st.selTags.filter(x => x !== t);
    preview();
  });
  $("#type-box").querySelectorAll("[data-y]").forEach(c => c.onclick = () => {
    c.classList.toggle("on");
    const t = c.dataset.y;
    st.selTypes = c.classList.contains("on") ? st.selTypes.concat([t]) : st.selTypes.filter(x => x !== t);
    preview();
  });
  function pickQuestions(){
    let qs = p.questions.slice();
    if(st.scope === "tag" && st.selTags.length) qs = qs.filter(q => (q.tags || []).some(t => st.selTags.includes(t)));
    if(st.scope === "type" && st.selTypes.length) qs = qs.filter(q => st.selTypes.includes(q.type));
    if(st.scope === "random" || cfg(mode === "exam" ? "exam.shuffleQuestions" : "practice.shuffleQuestions")) qs = shuffle(qs);
    if(st.scope === "random") qs = qs.slice(0, clamp(st.count, 1, qs.length));
    return qs;
  }
  function preview(){
    const qs = pickQuestions();
    $("#preview-box").innerHTML = '<span class="ai">ℹ️</span><div>本次将作答 <b>' + qs.length + '</b> 题，满分 <b>' +
      sum(qs.map(q=>q.score)) + '</b> 分' + (qs.length ? "（" + typeCount(qs).map(x=>typeName(x.type)+x.n).join("、") + "）" : "，<b>请调整筛选条件</b>") + '</div>';
  }
  $("#start").onclick = async () => {
    const qs = pickQuestions();
    if(!qs.length){ toast("没有符合条件的题目", "warn"); return }
    if(mode === "exam"){
      const d = $("#dur"); if(d) st.duration = clamp(toNum(d.value, 60), 1, 600);
      if(cfg("exam.notice")){
        const ok = await examNotice(p, qs, st);
        if(!ok) return;
      }
    }
    startQuiz({
      paper:p, questions:qs, mode,
      durationSec:mode === "exam" ? st.duration * 60 : ((cfg("practice.useTimer") ? st.duration * 60 : 0)),
      shuffleOptions:cfg(mode === "exam" ? "exam.shuffleOptions" : "practice.shuffleOptions"),
      layout:cfg(mode === "exam" ? "exam.layout" : "practice.layout") || (mode === "exam" ? "single" : "all"),
      title:p.title
    });
  };
  if(cfg("exam.detectSwitch") === undefined) setCfg("exam.detectSwitch", true);
  paintMode(); preview();
};
function examNotice(p, qs, st){
  return new Promise(resolve => {
    const e = S().exam;
    modal({
      title:"考前须知", closeOnBg:false,
      body:'<div class="alert warn"><span class="ai">📢</span><div>请仔细阅读以下考试规则，点击「我已阅读」后开始计时。</div></div>' +
        '<ol style="font-size:.88rem;line-height:2;padding-left:1.2rem;margin:.4rem 0">' +
        '<li>试卷：<b>' + esc(p.title) + '</b>，共 <b>' + qs.length + '</b> 题，满分 <b>' + sum(qs.map(q=>q.score)) + '</b> 分。</li>' +
        '<li>考试时长 <b>' + st.duration + '</b> 分钟，倒计时归零<b>自动交卷</b>。</li>' +
        '<li>可点击题号快速跳转，未答题目会标灰；支持「标记」待检查题目。</li>' +
        (e.detectSwitch !== false ? '<li>系统会检测<b>切屏 / 离开页面</b>行为，上限 <b>' + e.tabSwitchLimit + '</b> 次，超出后' + (e.tabSwitchAction === "force" ? "<b>强制交卷</b>" : "持续警告并记录在成绩报告中") + '。</li>' : "") +
        (e.disableCopy ? '<li>考试期间<b>禁止复制、粘贴与右键</b>，操作会被拦截并记录。</li>' : "") +
        '<li>交卷前可再次检查；交卷后不可修改答案。</li>' +
        (e.resumeEnabled ? '<li>若意外刷新或关闭页面，重新打开可<b>恢复答题进度与剩余时间</b>。</li>' : "") +
        '</ol>' +
        '<label class="check-row"><input type="checkbox" id="agree"> 我已阅读并承诺独立完成本次考试</label>',
      footer:'<button class="btn g" data-no>再想想</button><button class="btn p" id="yes" disabled>我已阅读，开始考试</button>',
      onMount(root, close){
        const ag = root.querySelector("#agree"), yes = root.querySelector("#yes");
        ag.onchange = () => { yes.disabled = !ag.checked };
        root.querySelector("[data-no]").onclick = () => { close(); resolve(false) };
        yes.onclick = () => { close(); resolve(true) };
      }
    });
  });
}
/* ========== 11. 答题引擎（练习 / 考试） ========== */
const Quiz = { s:null, timer:null, active:false, lastGuard:0, guardsOn:false };

function buildDisplayQ(q, shuffleOpts){
  const d = Object.assign({}, q);
  if(q.type === "judge"){
    let o = [{ key:"A", val:"true", text:"正确（√）" }, { key:"B", val:"false", text:"错误（×）" }];
    d._opts = shuffleOpts ? shuffle(o) : o;
    return d;
  }
  if(q.type === "single" || q.type === "multi"){
    const idx = (q.options || []).map((_,i) => i);
    const order = shuffleOpts ? shuffle(idx) : idx;
    d._opts = order.map((oi,pos) => ({ key:LETTERS[pos], val:LETTERS[oi], text:(q.options || [])[oi] }));
    return d;
  }
  d._blanks = blankCount(q);
  return d;
}
function startQuiz(o){
  const qs = (o.questions || []).map(q => buildDisplayQ(q, !!o.shuffleOptions));
  if(!qs.length){ toast("没有可作答的题目","warn"); return }
  const s = {
    id:uid("s"), paperId:o.paper ? o.paper.id : (o.paperId || ""),
    paperTitle:o.paper ? o.paper.title : (o.title || "临时组卷"),
    mode:o.mode, title:o.title || (o.paper ? o.paper.title : "临时组卷"),
    questions:qs, answers:{}, flags:{}, locked:{}, instantRes:{}, idx:0,
    layout:o.layout || "single",
    instant:o.mode === "practice" && !!cfg("practice.instantFeedback"),
    durationSec:o.durationSec || 0,
    startAt:now(), endAt:o.durationSec ? now() + o.durationSec * 1000 : 0,
    tabSwitch:0, copyBlocked:0, submitted:false, sourceWrong:!!o.sourceWrong,
    source: o.source || (o.paper ? { kind:"paper", filters:{ paperIds:[o.paper.id], subjects:(o.paper.subject ? [o.paper.subject] : []), types:[], tags:[], difficulty:[] }, questionRefs:qs.map(q => qref(o.paper.id, q.id)), collectionId:"" } : null)
  };
  Quiz.s = s; Quiz.active = true;
  go("quiz");
  Quiz.mountGuards();
  Quiz.startTimer();
  Quiz.saveDraft();
}
Quiz.remain = function(){ return Quiz.s && Quiz.s.endAt ? Math.max(0, Math.round((Quiz.s.endAt - Date.now())/1000)) : 0 };
Quiz.isAnswered = function(i){
  const s = Quiz.s, a = s.answers[i];
  if(a === undefined || a === null) return false;
  if(Array.isArray(a)) return a.some(x => String(x ?? "").trim() !== "");
  return String(a).trim() !== "";
};
Quiz.answeredCount = function(){ const s = Quiz.s; let n = 0; for(let i=0;i<s.questions.length;i++) if(Quiz.isAnswered(i)) n++; return n };
Quiz.saveDraft = function(){
  const s = Quiz.s; if(!s || s.submitted) return;
  try{
    store.set(KEY.draft, JSON.stringify({
      id:s.id, paperId:s.paperId, paperTitle:s.paperTitle, mode:s.mode, title:s.title,
      questions:s.questions, answers:s.answers, flags:s.flags, locked:s.locked, instantRes:s.instantRes,
      idx:s.idx, layout:s.layout, instant:s.instant, durationSec:s.durationSec,
      startAt:s.startAt, endAt:s.endAt, tabSwitch:s.tabSwitch, copyBlocked:s.copyBlocked, sourceWrong:s.sourceWrong,
      source:s.source || null
    }));
  }catch(e){}
};
Quiz.clearDraft = function(){ store.del(KEY.draft) };
Quiz.getDraft = function(){
  try{ const raw = store.get(KEY.draft); return raw ? JSON.parse(raw) : null }catch(e){ return null }
};
Quiz.startTimer = function(){
  clearInterval(Quiz.timer);
  Quiz.timer = setInterval(() => {
    const s = Quiz.s; if(!s) return;
    if(s.endAt){
      const r = Quiz.remain();
      const el = document.getElementById("timer");
      if(el){
        el.textContent = "⏱ " + fmtDur(r);
        const warn = cfg("exam.warnMinutes") * 60;
        el.className = "timer" + (r <= 60 ? " bad" : (r <= warn ? " warn" : ""));
      }
      if(r <= 0 && cfg("exam.autoSubmitOnTimeout")){ Quiz.submit({ auto:true, reason:"考试时间已到" }) }
      if(r % 10 === 0) Quiz.saveDraft();
    }
  }, 1000);
};
/* ---- 考场守护：切屏检测 + 防复制 ---- */
Quiz.onVis = function(){
  const s = Quiz.s; if(!s || s.submitted || s.mode !== "exam") return;
  if(cfg("exam.detectSwitch") === false) return;
  if(document.visibilityState === "visible") Quiz.flagSwitch("切换标签页 / 最小化");
};
Quiz.onBlur = function(){
  const s = Quiz.s; if(!s || s.submitted || s.mode !== "exam") return;
  if(cfg("exam.detectSwitch") === false) return;
  if(document.activeElement && /INPUT|TEXTAREA/.test(document.activeElement.tagName)) return;
  Quiz.flagSwitch("窗口失焦");
};
Quiz.flagSwitch = function(why){
  const t = Date.now();
  if(t - Quiz.lastGuard < 1500) return;
  Quiz.lastGuard = t;
  const s = Quiz.s; s.tabSwitch++;
  Quiz.saveDraft();
  const limit = toNum(cfg("exam.tabSwitchLimit"), 3);
  const force = cfg("exam.tabSwitchAction") === "force";
  const over = s.tabSwitch > limit;
  const msg = "⚠️ 检测到" + why + "！已切屏 " + s.tabSwitch + " 次" + (force ? "（上限 " + limit + " 次）" : "（已记录）");
  if(over && force){
    modal({ title:"强制交卷", closeOnBg:false,
      body:'<div class="alert bad"><span class="ai">🚫</span><div>切屏次数已达 <b>' + s.tabSwitch + '</b> 次，超过上限 <b>' + limit + '</b> 次，系统已强制交卷。该记录会保存在成绩报告中。</div></div>',
      footer:'<button class="btn p" data-close>查看成绩</button>',
      onMount(r,c){ r.querySelector("[data-close]").onclick = () => { c(); Quiz.submit({ auto:true, force:true, reason:"切屏超限强制交卷" }) } } });
    return;
  }
  if(over){
    modal({ title:"切屏警告", closeOnBg:false,
      body:'<div class="alert bad"><span class="ai">🚫</span><div><b>' + msg + '</b><br>已超出上限，本次行为已记入成绩报告。请立即返回答题界面。</div></div>',
      footer:'<button class="btn p" data-close>继续答题</button>' });
  } else {
    toast(msg, "warn", 3000);
  }
  const el = document.getElementById("switch-count");
  if(el) el.textContent = s.tabSwitch;
};
Quiz.onBlock = function(e){
  const s = Quiz.s; if(!s || s.submitted || s.mode !== "exam") return;
  const isCtx = e.type === "contextmenu";
  if(isCtx ? cfg("exam.disableRightClick") !== false : cfg("exam.disableCopy")){
    e.preventDefault();
    if(!isCtx){
      s.copyBlocked++;
      toast("考试期间禁止" + (e.type === "paste" ? "粘贴" : "复制") + "（已记录 " + s.copyBlocked + " 次）", "bad", 2200);
    } else {
      toast("考试期间已禁用右键菜单", "bad", 1600);
    }
  }
};
Quiz.onKey = function(e){
  const s = Quiz.s; if(!s || s.submitted) return;
  if(s.mode === "exam" && cfg("exam.disableCopy")){
    const k = e.key.toLowerCase();
    if((e.ctrlKey || e.metaKey) && ["c","v","x","a","p","s","u"].includes(k)){
      if(k === "s" || k === "p"){ e.preventDefault(); toast("考试期间禁止保存 / 打印页面","bad"); return }
      if(k === "c" || k === "v" || k === "x" || k === "a" || k === "u"){ e.preventDefault(); s.copyBlocked++; toast("考试期间禁止该快捷键操作（已记录）","bad"); return }
    }
  }
  if(s.layout === "single"){
    const q = s.questions[s.idx];
    if(!q) return;
    const tag = (document.activeElement && document.activeElement.tagName) || "";
    if(/INPUT|TEXTAREA/.test(tag)) return;
    if(e.key === "ArrowRight" || e.key === "PageDown"){ Quiz.goto(s.idx + 1) }
    else if(e.key === "ArrowLeft" || e.key === "PageUp"){ Quiz.goto(s.idx - 1) }
    else if(/^[a-zA-Z]$/.test(e.key) && q._opts){
      const up = e.key.toUpperCase();
      const o = q._opts.find(x => x.key === up);
      if(o){
        const el = document.querySelector('[data-opt="' + up + '"]');
        if(el && !el.classList.contains("dis")) el.click();
      }
    }
  }
};
Quiz.mountGuards = function(){
  if(Quiz.guardsOn) return;
  Quiz.guardsOn = true;
  document.addEventListener("visibilitychange", Quiz.onVis);
  window.addEventListener("blur", Quiz.onBlur);
  ["copy","cut","paste","contextmenu"].forEach(ev => document.addEventListener(ev, Quiz.onBlock));
  document.addEventListener("keydown", Quiz.onKey, true);
  if(Quiz.s && Quiz.s.mode === "exam" && cfg("exam.disableCopy")) document.body.classList.add("no-select");
};
Quiz.unmountGuards = function(){
  if(!Quiz.guardsOn) return;
  Quiz.guardsOn = false;
  document.removeEventListener("visibilitychange", Quiz.onVis);
  window.removeEventListener("blur", Quiz.onBlur);
  ["copy","cut","paste","contextmenu"].forEach(ev => document.removeEventListener(ev, Quiz.onBlock));
  document.removeEventListener("keydown", Quiz.onKey, true);
  document.body.classList.remove("no-select");
};
Quiz.goto = function(i){
  const s = Quiz.s; if(!s) return;
  const n = s.questions.length;
  s.idx = clamp(i, 0, n-1);
  if(s.layout === "all"){
    const el = document.getElementById("qc-" + s.idx);
    if(el) el.scrollIntoView({ behavior:"smooth", block:"start" });
  } else {
    Quiz.paint();
  }
  Quiz.refreshNav(); Quiz.saveDraft();
};
/* ---- 渲染 ---- */
ROUTES.quiz = function(){
  const s = Quiz.s;
  if(!s){ go("home"); return }
  Quiz.mountGuards();
  const isExam = s.mode === "exam";
  const showNav = cfg(isExam ? "exam.showNav" : "practice.showNav") !== false;
  $view.innerHTML =
    '<div class="quiz-head">' +
      '<button class="icon-btn" id="q-exit" title="退出" aria-label="退出">✕</button>' +
      '<div class="qh-title"><b>' + esc(s.title) + '</b><span>' + (isExam ? "📝 考试模式" : "✏️ 练习模式") +
        ' · <b id="pos-txt">' + (s.idx+1) + '</b>/' + s.questions.length +
        (isExam ? ' · 切屏 <b id="switch-count">' + s.tabSwitch + '</b> 次' : "") + '</span></div>' +
      (cfg("exam.showProgress") || !isExam ? '<div class="progress" title="答题进度"><i id="pbar" style="width:0%"></i></div>' : "") +
      (s.endAt ? '<div class="timer" id="timer">⏱ ' + fmtDur(Quiz.remain()) + '</div>' : '<div class="timer" id="timer-up">⏱ 00:00</div>') +
      (showNav ? '<button class="btn s g only-mobile" id="q-navbtn">题号</button>' : '') +
      '<button class="btn s p" id="q-submit">' + (isExam ? "交卷" : "完成") + '</button>' +
    '</div>' +
    '<div class="quiz-layout">' +
      '<div id="q-main"></div>' +
      (showNav ? '<aside class="quiz-side" id="q-side"></aside>' : '') +
    '</div>' +
    '<div class="qfoot" id="q-foot"></div>';
  document.getElementById("q-exit").onclick = () => Quiz.quit();
  document.getElementById("q-submit").onclick = () => Quiz.submit({});
  const nb = document.getElementById("q-navbtn");
  if(nb) nb.onclick = () => openNavDrawer();
  Quiz.paint();
  Quiz.paintSide();
  Quiz.paintFoot();
  Quiz.refreshNav();
  if(!s.endAt) Quiz.startUpTimer();
};
Quiz.startUpTimer = function(){
  clearInterval(Quiz.upTimer);
  Quiz.upTimer = setInterval(() => {
    const el = document.getElementById("timer-up");
    if(el && Quiz.s) el.textContent = "⏱ " + fmtDur(Math.round((Date.now() - Quiz.s.startAt)/1000));
  }, 1000);
};
Quiz.cardHTML = function(i){
  const s = Quiz.s, q = s.questions[i];
  const inst = s.instant && s.locked[i];
  const r = inst ? s.instantRes[i] : null;
  const flagged = s.flags[i];
  let body = "";
  if(q._opts){
    const ua = s.answers[i];
    const selVals = q.type === "multi" ? (Array.isArray(ua) ? ua : []) : (ua === undefined ? [] : [ua]);
    const rightVals = q.type === "judge"
      ? [normJudge(q.answer, true) ? "true" : "false"]
      : (lettersFromAnswer(q.answer, q.options || []) || "").split("");
    body = '<div class="opts">' + q._opts.map(o => {
      let cls = "opt" + (q.type === "multi" ? " multi" : "");
      if(selVals.includes(o.val)) cls += " sel";
      if(inst){
        cls += " dis";
        const isRight = rightVals.includes(o.val);
        if(isRight) cls += " right";
        else if(selVals.includes(o.val)) cls += " wrong";
      }
      const mark = inst ? (rightVals.includes(o.val) ? " ✅" : (selVals.includes(o.val) ? " ❌" : "")) : "";
      return '<button type="button" class="' + cls + '" data-opt="' + o.key + '" data-i="' + i + '"' + (inst ? " disabled" : "") + '>' +
        '<span class="k">' + o.key + '</span><span class="ot">' + rich(o.text) + mark + '</span></button>';
    }).join("") + '</div>';
    if(q.type === "multi" && !inst) body += '<div class="hint" style="margin-top:.4rem">多选题：选完后点下方「确认本题」</div>';
  } else if(q.type === "fill"){
    const n = q._blanks || 1;
    const ua = s.answers[i];
    const arr = Array.isArray(ua) ? ua : (n === 1 ? [ua === undefined ? "" : ua] : String(ua || "").split("||"));
    body = '<div class="fill-group">' + Array.from({length:n}, (_,k) =>
      '<div class="fg-row"><span class="fg-k">第 ' + (k+1) + ' 空</span>' +
      '<input class="fill-input" data-fill="' + i + '" data-b="' + k + '" value="' + esc(arr[k] ?? "") + '" placeholder="请输入答案"' + (inst ? " disabled" : "") + '></div>').join("") + '</div>';
  } else if(q.type === "short_answer"){
    body = '<textarea class="textarea" data-short="' + i + '" placeholder="请输入你的答案…" style="min-height:7rem"' + (inst ? " disabled" : "") + '>' + esc(s.answers[i] ?? "") + '</textarea>';
  } else {
    body = '<input class="input" data-fill="' + i + '" data-b="0" value="' + esc(s.answers[i] ?? "") + '" placeholder="请输入答案"' + (inst ? " disabled" : "") + '>';
  }
  let tail = "";
  if(inst && r){
    const okk = r.correct;
    tail = '<div class="explain ' + (okk ? "ok" : "bad") + '"><b>' + (okk ? "✅ 回答正确" : (r.partial ? "🟡 部分正确" : "❌ 回答错误")) +
      (r.needManual ? "（待人工批阅）" : "（" + r.got + " / " + r.full + " 分）") + '</b>' +
      '<div class="ans-line"><span class="you">你的答案：<b class="' + (okk ? "right-a" : "wrong-a") + '">' + esc(r.userDisplay) + '</b></span>' +
      '<span class="right-a">参考答案：<b>' + esc(r.answerDisplay) + '</b></span></div>' +
      (s.aiBusy && s.aiBusy[i] ? '<div class="small" style="margin-top:.3rem;color:var(--primary);font-weight:600">🤖 AI 正在复核本题…</div>' : "") +
      (r.note ? '<div class="small muted" style="margin-top:.3rem">' + esc(r.note) + '</div>' : "") +
      (cfg("practice.showExplanation") && q.explanation ? '<div style="margin-top:.45rem"><b>📖 解析</b>' + rich(q.explanation) + '</div>' : "") +
      (cfg("practice.allowRetry") ? '<div style="margin-top:.6rem"><button class="btn s g" data-retry="' + i + '">🔄 重做本题</button>' +
        '<button class="btn s g" data-addwrong="' + i + '">📕 加入错题集</button>' +
        '<button class="btn s" data-ai="' + i + '">🤖 AI 讲解</button></div>' :
        '<div style="margin-top:.6rem"><button class="btn s" data-ai="' + i + '">🤖 AI 讲解</button></div>') +
      '</div>';
  } else if(!s.instant && q.explanation && s.mode === "practice" && cfg("practice.showExplanation") && cfg("practice.instantFeedback") === false && false){
    tail = "";
  }
  return '<div class="qcard' + (flagged ? " flagged" : "") + (inst ? (r.correct ? " ans-ok" : " ans-no") : "") + '" id="qc-' + i + '" data-card="' + i + '">' +
    '<div class="qmeta"><span class="qno">第 ' + (i+1) + ' 题</span><span class="badge ' + q.type + '">' + typeName(q.type) + '</span>' +
      '<span class="badge gray">' + q.score + ' 分</span>' +
      (q.tags && q.tags.length ? q.tags.map(t => '<span class="tag">' + esc(t) + '</span>').join("") : "") +
      '<span class="grow"></span>' +
      '<button class="btn s ' + (flagged ? "" : "g") + '" data-flag="' + i + '" style="' + (flagged ? "background:var(--warn-s);color:var(--warn);border-color:transparent" : "") + '">' + (flagged ? "🚩 已标记" : "🏳 标记") + '</button></div>' +
    '<div class="qtext">' + rich(q.question) + '</div>' + body + tail +
    (s.instant && !s.locked[i] && (q.type === "multi" || q.type === "fill" || q.type === "short_answer")
      ? '<div style="margin-top:.7rem"><button class="btn p s" data-confirm="' + i + '">✔ 确认本题</button></div>' : "") +
  '</div>';
};
Quiz.paint = function(){
  const s = Quiz.s; if(!s) return;
  const main = document.getElementById("q-main");
  if(!main) return;
  if(s.layout === "all"){
    if(main.dataset.built === s.id){ Quiz.refreshCurrentOnly(); return }
    main.innerHTML = s.questions.map((_,i) => Quiz.cardHTML(i)).join("");
    main.dataset.built = s.id;
  } else {
    main.innerHTML = Quiz.cardHTML(s.idx);
  }
  Quiz.bindCards(main);
  const pt = document.getElementById("pos-txt");
  if(pt) pt.textContent = s.idx + 1;
};
Quiz.refreshCurrentOnly = function(){
  const s = Quiz.s;
  const main = document.getElementById("q-main");
  if(!main) return;
  if(s.layout === "all"){
    for(let i=0;i<s.questions.length;i++){
      const old = document.getElementById("qc-" + i);
      if(old && (s.instant && s.locked[i])){
        const tmp = document.createElement("div");
        tmp.innerHTML = Quiz.cardHTML(i);
        old.replaceWith(tmp.firstElementChild);
      }
    }
  }
  Quiz.bindCards(main);
};
Quiz.bindCards = function(root){
  const s = Quiz.s;
  root.querySelectorAll("[data-opt]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => {
      const i = +b.dataset.i, q = s.questions[i], o = q._opts.find(x => x.key === b.dataset.opt);
      if(!o || s.locked[i]) return;
      if(q.type === "multi"){
        const cur = Array.isArray(s.answers[i]) ? s.answers[i].slice() : [];
        const at = cur.indexOf(o.val);
        if(at >= 0) cur.splice(at,1); else cur.push(o.val);
        cur.sort();
        s.answers[i] = cur;
      } else {
        s.answers[i] = o.val;
        if(s.instant) Quiz.lockIn(i);
      }
      Quiz.afterChange(i);
    };
  });
  root.querySelectorAll("[data-fill]").forEach(inp => {
    if(inp.dataset.bound) return; inp.dataset.bound = "1";
    const i = +inp.dataset.fill, b = +inp.dataset.b, q = s.questions[i];
    const write = () => {
      const n = q._blanks || 1;
      if(n === 1 && !Array.isArray(s.answers[i])) s.answers[i] = inp.value;
      else {
        const arr = Array.isArray(s.answers[i]) ? s.answers[i].slice() : Array.from({length:n}, () => "");
        arr[b] = inp.value; s.answers[i] = arr;
      }
      Quiz.afterChange(i, true);
    };
    inp.oninput = write; inp.onchange = write;
  });
  root.querySelectorAll("[data-short]").forEach(ta => {
    if(ta.dataset.bound) return; ta.dataset.bound = "1";
    const i = +ta.dataset.short;
    const write = () => { s.answers[i] = ta.value; Quiz.afterChange(i, true) };
    ta.oninput = write; ta.onchange = write;
  });
  root.querySelectorAll("[data-flag]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => {
      const i = +b.dataset.flag;
      s.flags[i] = !s.flags[i];
      toast(s.flags[i] ? "已标记，可在题号面板查看" : "已取消标记", "ok", 1300);
      if(s.layout === "single") Quiz.paint(); else {
        const card = document.getElementById("qc-" + i);
        if(card) card.classList.toggle("flagged", !!s.flags[i]);
      }
      Quiz.paintSide(); Quiz.refreshNav(); Quiz.saveDraft();
    };
  });
  root.querySelectorAll("[data-confirm]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => { const i = +b.dataset.confirm; if(!Quiz.isAnswered(i)){ toast("请先作答","warn"); return } Quiz.confirmAnswer(i); };
  });
  root.querySelectorAll("[data-retry]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => {
      const i = +b.dataset.retry;
      delete s.locked[i]; delete s.instantRes[i]; delete s.answers[i];
      toast("已重置本题，请重新作答","ok",1400);
      Quiz.paint(); Quiz.refreshNav(); Quiz.saveDraft();
    };
  });
  root.querySelectorAll("[data-addwrong]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => addWrongFromSession(s, +b.dataset.addwrong, true);
  });
  root.querySelectorAll("[data-ai]").forEach(b => {
    if(b.dataset.bound) return; b.dataset.bound = "1";
    b.onclick = () => { const i = +b.dataset.ai; openAIChat(stripDisplay(s.questions[i]), { userAnswer:s.answers[i], label:"第 " + (i+1) + " 题" }); };
  });
};
Quiz.lockIn = function(i){
  const s = Quiz.s;
  const q = s.questions[i];
  s.instantRes[i] = gradeOne(stripDisplay(q), s.answers[i]);
  s.locked[i] = true;
  const r = s.instantRes[i];
  /* 走 AI 复核的题先不收错题，等复核结果出来再定 */
  if(!aiGradeEligible(stripDisplay(q), r) && r.correct === false && cfg("wrong.autoCollect") && cfg("practice.autoCollectWrong") !== false){
    addWrongFromSession(s, i, false);
  }
};
/* 确认本题：本地判分 →（按设置）AI 复核 → 收集错题 */
Quiz.confirmAnswer = async function(i){
  const s = Quiz.s;
  if(!s) return;
  const q = s.questions[i];
  Quiz.lockIn(i);
  const r0 = s.instantRes[i];
  if(aiGradeEligible(stripDisplay(q), r0)){
    s.aiBusy = s.aiBusy || {};
    s.aiBusy[i] = true;
    Quiz.afterChange(i);
    try{
      const v = await aiGradeOne(stripDisplay(q), s.answers[i], r0);
      if(v) applyAIVerdict(s.instantRes[i], v, Number(r0.full) || Number(q.score) || 5);
      else toast("AI 没给出可识别的判定，已按本地规则计分", "warn", 2800);
    }catch(e){ toast("AI 批改失败：" + e.message, "bad", 4200) }
    s.aiBusy[i] = false;
  }
  const r = s.instantRes[i];
  if(r && r.correct === false && cfg("wrong.autoCollect") && cfg("practice.autoCollectWrong") !== false){
    addWrongFromSession(s, i, false);
  }
  Quiz.afterChange(i);
};
function stripDisplay(q){
  const o = Object.assign({}, q);
  delete o._opts; delete o._blanks;
  return o;
}
Quiz.afterChange = function(i, silent){
  const s = Quiz.s;
  if(!silent){
    if(s.layout === "single") Quiz.paint(); else {
      const old = document.getElementById("qc-" + i);
      if(old && s.instant && s.locked[i]){
        const tmp = document.createElement("div");
        tmp.innerHTML = Quiz.cardHTML(i);
        old.replaceWith(tmp.firstElementChild);
        Quiz.bindCards(document.getElementById("q-main"));
      } else if(old){
        old.querySelectorAll("[data-opt]").forEach(b => {
          const o = s.questions[i]._opts.find(x => x.key === b.dataset.opt);
          const ua = s.answers[i];
          const sel = s.questions[i].type === "multi" ? (Array.isArray(ua) ? ua.includes(o.val) : false) : ua === o.val;
          b.classList.toggle("sel", sel);
        });
      }
    }
  }
  Quiz.refreshNav();
  clearTimeout(Quiz._sv); Quiz._sv = setTimeout(() => Quiz.saveDraft(), 400);
};
Quiz.paintSide = function(){
  const s = Quiz.s; const side = document.getElementById("q-side");
  if(!side) return;
  side.innerHTML = Quiz.navHTML();
  Quiz.bindNav(side);
};
Quiz.navHTML = function(){
  const s = Quiz.s;
  const cells = s.questions.map((q,i) => {
    let cls = "qn";
    if(Quiz.isAnswered(i)) cls += " done";
    if(s.flags[i]) cls += " flag";
    if(i === s.idx && s.layout === "single") cls += " cur";
    if(s.instant && s.instantRes[i]) cls += s.instantRes[i].correct ? " right" : " wrong";
    return '<button class="' + cls + '" data-jump="' + i + '" title="第 ' + (i+1) + ' 题">' + (i+1) + '</button>';
  }).join("");
  const done = Quiz.answeredCount();
  return '<div class="qnav"><div class="qnav-h"><b>答题卡</b><span class="small muted">' + done + '/' + s.questions.length + ' 已答</span></div>' +
    '<div class="progress" style="margin-bottom:.6rem"><i style="width:' + pct(done, s.questions.length) + '%"></i></div>' +
    '<div class="qnav-grid">' + cells + '</div>' +
    '<div class="legend"><span><i style="background:var(--primary-s);border:1px solid var(--primary)"></i>已答</span>' +
    '<span><i style="background:var(--surface2);border:1px solid var(--line)"></i>未答</span>' +
    '<span><i style="background:var(--warn)"></i>已标记</span>' +
    (s.instant ? '<span><i style="background:var(--ok-s);border:1px solid var(--ok)"></i>答对</span><span><i style="background:var(--bad-s);border:1px solid var(--bad)"></i>答错</span>' : "") +
    '</div>' +
    '<div class="col" style="margin-top:.8rem;gap:.4rem">' +
      '<button class="btn p b" data-submit>' + (s.mode === "exam" ? "📤 交卷" : "✅ 完成练习") + '</button>' +
      '<button class="btn g b s" data-exit>退出</button>' +
    '</div></div>';
};
Quiz.bindNav = function(root){
  const s = Quiz.s;
  root.querySelectorAll("[data-jump]").forEach(b => b.onclick = () => { Quiz.goto(+b.dataset.jump); closeDrawer() });
  const sb = root.querySelector("[data-submit]"); if(sb) sb.onclick = () => { closeDrawer(); Quiz.submit({}) };
  const eb = root.querySelector("[data-exit]"); if(eb) eb.onclick = () => { closeDrawer(); Quiz.quit() };
};
Quiz.refreshNav = function(){
  const s = Quiz.s;
  const side = document.getElementById("q-side");
  if(side){ side.innerHTML = Quiz.navHTML(); Quiz.bindNav(side) }
  const dr = document.getElementById("drawer-nav");
  if(dr){ dr.innerHTML = Quiz.navHTML(); Quiz.bindNav(dr) }
  const pb = document.getElementById("pbar");
  if(pb) pb.style.width = pct(Quiz.answeredCount(), s.questions.length) + "%";
  const pt = document.getElementById("pos-txt");
  if(pt) pt.textContent = s.idx + 1;
};
Quiz.paintFoot = function(){
  const s = Quiz.s; const f = document.getElementById("q-foot");
  if(!f) return;
  const showNav = cfg(s.mode === "exam" ? "exam.showNav" : "practice.showNav") !== false;
  if(s.layout === "all"){
    f.innerHTML = '<span class="small muted grow">整卷模式：共 ' + s.questions.length + ' 题，已答 <b id="fdone">' + Quiz.answeredCount() + '</b> 题</span>' +
      '<button class="btn s g" data-top>回到顶部</button>' +
      '<button class="btn s g only-mobile" data-navopen>题号</button>' +
      '<button class="btn s p" data-submit>' + (s.mode === "exam" ? "交卷" : "完成") + '</button>';
    f.querySelector("[data-top]").onclick = () => window.scrollTo({ top:0, behavior:"smooth" });
  } else {
    f.innerHTML = '<button class="btn s g" data-prev' + (s.idx <= 0 ? " disabled" : "") + '>← 上一题</button>' +
      '<button class="btn s g" data-navopen>☰ 题号</button>' +
      '<span class="grow"></span>' +
      (s.idx < s.questions.length-1
        ? '<button class="btn s p" data-next>下一题 →</button>'
        : '<button class="btn s p" data-submit>' + (s.mode === "exam" ? "📤 交卷" : "✅ 完成") + '</button>');
    const pv = f.querySelector("[data-prev]"); if(pv) pv.onclick = () => Quiz.goto(s.idx - 1);
    const nx = f.querySelector("[data-next]"); if(nx) nx.onclick = () => Quiz.goto(s.idx + 1);
  }
  if(!showNav) f.querySelectorAll("[data-navopen]").forEach(b => b.remove());
  const sb = f.querySelector("[data-submit]"); if(sb) sb.onclick = () => Quiz.submit({});
  const nb = f.querySelector("[data-navopen]"); if(nb) nb.onclick = () => openNavDrawer();
};
function openNavDrawer(){
  let mask = document.getElementById("drawer-mask"), dr = document.getElementById("drawer");
  if(!mask){
    mask = document.createElement("div"); mask.id = "drawer-mask"; mask.className = "drawer-mask";
    dr = document.createElement("div"); dr.id = "drawer"; dr.className = "drawer";
    document.body.appendChild(mask); document.body.appendChild(dr);
    mask.onclick = closeDrawer;
  }
  dr.innerHTML = '<div class="drawer-h"><b>答题卡</b><button class="icon-btn" id="dr-close">✕</button></div><div id="drawer-nav"></div>';
  document.getElementById("dr-close").onclick = closeDrawer;
  if(Quiz.s){ const dn = document.getElementById("drawer-nav"); dn.innerHTML = Quiz.navHTML(); Quiz.bindNav(dn) }
  requestAnimationFrame(() => { mask.classList.add("on"); dr.classList.add("on") });
}
function closeDrawer(){
  const m = document.getElementById("drawer-mask"), d = document.getElementById("drawer");
  if(m) m.classList.remove("on"); if(d) d.classList.remove("on");
}
Quiz.quit = async function(){
  const s = Quiz.s; if(!s) return;
  const keep = s.mode === "exam" && cfg("exam.resumeEnabled") !== false;
  const ok = await confirmBox({
    title:"退出作答",
    html: keep
      ? "当前是考试模式且已开启<b>断点续考</b>，退出后进度与剩余时间会被保留，下次打开本页面可继续作答。<br>确定退出？"
      : "退出后本次作答进度将被清除，确定退出？",
    okText:"退出", danger:true
  });
  if(!ok) return;
  if(!keep) Quiz.clearDraft();
  Quiz.teardown();
  go("home");
};
Quiz.teardown = function(){
  clearInterval(Quiz.timer); clearInterval(Quiz.upTimer);
  Quiz.unmountGuards();
  Quiz.active = false;
  closeDrawer();
};
Quiz.submit = async function(opt){
  const s = Quiz.s; if(!s || s.submitted) return;
  opt = opt || {};
  const un = s.questions.length - Quiz.answeredCount();
  const flagged = Object.keys(s.flags).filter(k => s.flags[k]).length;
  if(!opt.auto && !opt.force && (s.mode === "exam" ? cfg("exam.confirmSubmit") !== false : true)){
    const ok = await confirmBox({
      title: s.mode === "exam" ? "确认交卷" : "完成练习",
      html:'<div class="stat-grid" style="margin-bottom:.7rem">' +
        '<div class="stat p"><div class="stat-v">' + Quiz.answeredCount() + '</div><div class="stat-l">已答题</div></div>' +
        '<div class="stat ' + (un ? "bad" : "ok") + '"><div class="stat-v">' + un + '</div><div class="stat-l">未答题</div></div>' +
        '<div class="stat warn"><div class="stat-v">' + flagged + '</div><div class="stat-l">已标记</div></div>' +
        '<div class="stat"><div class="stat-v">' + fmtDur(s.endAt ? (s.durationSec - Quiz.remain()) : Math.round((Date.now()-s.startAt)/1000)) + '</div><div class="stat-l">用时</div></div>' +
        '</div>' + (un ? '<div class="alert warn"><span class="ai">⚠️</span><div>还有 <b>' + un + '</b> 题未作答，交卷后不可修改。</div></div>' : "") +
        (opt.reason ? '<div class="alert bad"><span class="ai">⏰</span><div>' + esc(opt.reason) + '</div></div>' : ""),
      okText:"确认交卷", cancelText:"继续检查"
    });
    if(!ok) return;
  }
  s.submitted = true;
  const answers = s.questions.map((_,i) => s.answers[i]);
  const res = gradePaper(s.questions.map(stripDisplay), answers);
  await aiReviewPaper(s.questions, answers, res);
  const usedSec = Math.round(((s.endAt ? Math.min(s.endAt, Date.now()) : Date.now()) - s.startAt)/1000);
  const originRefs = (s.source && Array.isArray(s.source.questionRefs) && s.source.questionRefs.length === s.questions.length)
    ? s.source.questionRefs
    : s.questions.map(q => qref(s.paperId, q._originQuestionId || q.id));
  const record = {
    id:s.id, paperId:s.paperId, paperTitle:s.paperTitle, mode:s.mode, title:s.title,
    subject:(s.source && s.source.filters && Array.isArray(s.source.filters.subjects) && s.source.filters.subjects[0]) || ((findPaper(s.paperId) || {}).subject || ""),
    startAt:s.startAt, endTime:now(), usedSec, durationSec:s.durationSec,
    fullScore:res.fullScore, gotScore:res.gotScore, autoFull:res.autoFull, autoGot:res.autoGot,
    pending:res.pending, correctCount:res.correctCount, wrongCount:res.wrongCount,
    tabSwitch:s.tabSwitch, copyBlocked:s.copyBlocked, sourceWrong:!!s.sourceWrong,
    force:!!opt.force, reason:opt.reason || "",
    source: s.source || null,
    items:res.details.map((d,i) => {
      const rawQ = stripDisplay(s.questions[i]);
      const qcopy = Object.assign({}, rawQ, { options:(rawQ.options || []).slice() });
      delete qcopy._originPaperId; delete qcopy._originQuestionId;
      return {
        q:qcopy,
        opts:(s.questions[i]._opts ? s.questions[i]._opts.map(o => Object.assign({}, o)) : null),
        userAnswer:answers[i] === undefined ? "" : answers[i],
        r:d
      };
    })
  };
  syncNewerRemoteBeforeLocalChangeWeb();
  recordDailyPracticeWeb(originRefs, usedSec);
  DB.records.push(record);
  while(DB.records.length > 60) DB.records.shift();
  DB.stats.totalAttempts = (DB.stats.totalAttempts || 0) + 1;
  DB.stats.totalAnswered = (DB.stats.totalAnswered || 0) + s.questions.length;
  let collected = 0;
  if(cfg("wrong.autoCollect")){
    res.details.forEach((d,i) => {
      if(d.correct === false && !s.sourceWrong){ if(addWrongItem(s.questions[i], answers[i], d, s, originRefs[i])) collected++ }
    });
  }
  saveDB(true);
  Quiz.clearDraft();
  Quiz.teardown();
  go("result", { id:record.id, live:true, collected });
};
/* ========== 12. 错题集数据操作 ========== */
function wrongKey(q, paperId){
  return (paperId || "") + "|" + (q.id || "") + "|" + String(q.question || "").replace(/\s+/g,"").slice(0,60);
}
function addWrongItem(q, userAnswer, d, s, originRef){
  const qo = stripDisplay(q);
  delete qo._originPaperId; delete qo._originQuestionId;
  let originPaperId = (s && s.paperId) || "";
  let originQid = qo.id || "";
  const pr = parseQRef(originRef);
  if(pr){ originPaperId = pr.paperId; originQid = pr.questionId }
  else if(q._originPaperId){ originPaperId = q._originPaperId; originQid = q._originQuestionId || originQid }
  else if(String(originQid).includes(":")){ const p2 = parseQRef(originQid); if(p2){ originPaperId = p2.paperId; originQid = p2.questionId } }
  qo.id = originQid;
  const baseKey = wrongKey(qo, originPaperId);
  const dedupe = cfg("wrong.dedupe") !== false;
  const key = dedupe ? baseKey : baseKey + "@" + now();
  const it = dedupe ? DB.wrong.find(w => w.key === baseKey) : null;
  const paperTitle = (findPaper(originPaperId) || {}).title || (s ? s.paperTitle : "手动添加");
  const payload = {
    type:qo.type, tags:qo.tags || [], question:qo,
    userAnswer:(userAnswer === undefined || userAnswer === null) ? "" : userAnswer,
    answer:qo.answer, got:d ? d.got : 0, full:d ? d.full : toNum(qo.score,5),
    lastAt:now(), updatedAt:isoNow(), mastered:false
  };
  if(it){
    it.wrongCount = (it.wrongCount || 1) + 1;
    Object.assign(it, payload);
    return false;
  }
  DB.wrong.unshift(Object.assign({
    id:uid("w"), key, paperId:originPaperId, paperTitle:paperTitle,
    wrongCount:1, firstAt:now(), source:s ? "auto" : "manual"
  }, payload));
  const max = toNum(cfg("wrong.maxItems"), 1000);
  while(DB.wrong.length > max) DB.wrong.pop();
  return true;
}
function addWrongFromSession(s, i, manual){
  syncNewerRemoteBeforeLocalChangeWeb();
  const q = s.questions[i];
  const d = s.instantRes[i] || gradeOne(stripDisplay(q), s.answers[i]);
  const isNew = addWrongItem(q, s.answers[i], d, s);
  saveDB(true);
  toast(isNew ? "已加入错题集 📕" : "错题集已更新（累计错 " + ((DB.wrong.find(w=>w.key===wrongKey(stripDisplay(q), s.paperId))||{wrongCount:1}).wrongCount) + " 次）", "ok");
  Quiz.refreshNav();
}
function removeWrong(id){
  DB.wrong = DB.wrong.filter(w => w.id !== id);
  saveDB(true);
}
function startFromWrong(items, mode, title){
  const qs = [];
  items.forEach(it => {
    const q = Object.assign({}, it.question);
    if(!q.question) return;
    q.score = toNum(q.score, 5);
    qs.push(q);
  });
  if(!qs.length){ toast("没有可练习的错题","warn"); return }
  const isExam = mode === "exam";
  const order = (isExam && cfg("exam.shuffleQuestions")) || (!isExam && cfg("practice.shuffleQuestions")) ? shuffle(qs) : qs;
  startQuiz({
    paper:null, paperId:"__wrong__", questions:order, mode,
    title:title || "错题重做",
    durationSec:isExam ? Math.max(5, Math.ceil(order.length * 1.2)) * 60 : (cfg("practice.useTimer") ? order.length * 60 : 0),
    shuffleOptions:isExam ? cfg("exam.shuffleOptions") : cfg("practice.shuffleOptions"),
    layout:isExam ? "single" : (cfg("practice.layout") || "all"),
    sourceWrong:true
  });
}

/* ========== 13. 成绩报告 ========== */
function recomputeRecord(rec){
  const items = rec.items || [];
  rec.fullScore = round1(sum(items.map(x => toNum(x.r.full,0))));
  rec.gotScore = round1(sum(items.map(x => toNum(x.r.got,0))));
  rec.pending = items.filter(x => x.r.needManual).length;
  rec.correctCount = items.filter(x => x.r.correct === true).length;
  rec.wrongCount = items.filter(x => x.r.correct === false).length;
  return rec;
}
function gradeManual(rec, i, score){
  const it = rec.items[i];
  const full = toNum(it.r.full, 5);
  const g = clamp(toNum(score, 0), 0, full);
  it.r.got = round1(g);
  it.r.needManual = false;
  it.r.correct = g >= full * 0.6;
  it.r.ratio = full ? g/full : 0;
  it.r.note = "人工批阅";
  if(!it.r.correct && cfg("wrong.autoCollect")){
    addWrongItem(Object.assign({}, it.q, { score:full }), it.userAnswer, it.r, { paperId:rec.paperId, paperTitle:rec.paperTitle });
  }
  recomputeRecord(rec); saveDB(true);
}
ROUTES.result = function(params){
  const rec = (DB.records || []).find(r => r.id === params.id);
  if(!rec){ $view.innerHTML = emptyBox("🔍","记录不存在","", '<button class="btn p" onclick="go(\'records\')">查看历史记录</button>'); return }
  recomputeRecord(rec);
  const rate = rec.fullScore ? Math.round(rec.gotScore / rec.fullScore * 100) : 0;
  const C = 2 * Math.PI * 52;
  const color = rate >= 85 ? "var(--ok)" : rate >= 60 ? "var(--primary)" : "var(--bad)";
  let filter = params.filter || "all";
  const byType = {};
  rec.items.forEach(it => {
    const t = it.q.type || "other";
    byType[t] = byType[t] || { n:0, ok:0, full:0, got:0 };
    byType[t].n++; byType[t].full += toNum(it.r.full,0); byType[t].got += toNum(it.r.got,0);
    if(it.r.correct === true) byType[t].ok++;
  });
  const pendingItems = rec.items.map((it,i) => ({it,i})).filter(x => x.it.r.needManual);

  $view.innerHTML =
    '<div class="row" style="margin-bottom:.8rem"><button class="btn s g" data-back>← 返回</button>' +
      '<span class="grow"></span>' +
      '<button class="btn s g" data-act="print">🖨 打印</button>' +
      '<button class="btn s g" data-act="export">⬇️ 导出报告</button></div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<div class="score-hero">' +
        '<div class="ring"><svg viewBox="0 0 120 120">' +
          '<circle cx="60" cy="60" r="52" fill="none" stroke="var(--surface3)" stroke-width="11"></circle>' +
          '<circle cx="60" cy="60" r="52" fill="none" stroke="' + color + '" stroke-width="11" stroke-linecap="round" ' +
            'stroke-dasharray="' + C + '" stroke-dashoffset="' + (C - C*rate/100) + '"></circle></svg>' +
          '<div class="ring-txt"><div><b style="color:' + color + '">' + rate + '%</b><span>得分率</span></div></div></div>' +
        '<div class="sh-info grow">' +
          '<h2 style="margin:0 0 .3rem;font-size:1.12rem">' + esc(rec.title || rec.paperTitle) + '</h2>' +
          '<div class="row" style="gap:.35rem;flex-wrap:wrap;margin-bottom:.5rem">' +
            '<span class="badge ' + (rec.mode === "exam" ? "single" : "ok") + '">' + (rec.mode === "exam" ? "📝 考试" : "✏️ 练习") + '</span>' +
            (rec.force ? '<span class="badge bad">强制交卷</span>' : "") +
            (rec.pending ? '<span class="badge warn">含 ' + rec.pending + ' 题待批阅</span>' : "") +
            '<span class="badge gray">' + fmtDate(rec.endTime) + '</span></div>' +
          '<div class="sh-row"><span>得分 / 满分</span><b style="font-size:1.05rem;color:' + color + '">' + round1(rec.gotScore) + ' / ' + rec.fullScore + ' 分</b></div>' +
          '<div class="sh-row"><span>答对 / 答错 / 未答</span><b>' + rec.correctCount + ' / ' + rec.wrongCount + ' / ' + Math.max(0, rec.items.length - rec.correctCount - rec.wrongCount) + ' 题</b></div>' +
          '<div class="sh-row"><span>用时</span><b>' + fmtDurCn(rec.usedSec || 0) + (rec.durationSec ? " / 限 " + fmtDurCn(rec.durationSec) : "") + '</b></div>' +
          (rec.mode === "exam" ? '<div class="sh-row"><span>切屏次数 / 违规复制</span><b style="color:' + (rec.tabSwitch ? "var(--bad)" : "inherit") + '">' + (rec.tabSwitch||0) + ' 次 / ' + (rec.copyBlocked||0) + ' 次</b></div>' : "") +
          (rec.reason ? '<div class="sh-row"><span>交卷原因</span><b>' + esc(rec.reason) + '</b></div>' : "") +
        '</div>' +
      '</div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:1rem">' +
      '<h3 style="margin:0 0 .7rem;font-size:.95rem">📊 分题型得分</h3>' +
      '<div class="typebars">' +
        Object.keys(byType).map(t => {
          const b = byType[t], p = b.full ? Math.round(b.got/b.full*100) : 0;
          return '<div class="tb-row"><span>' + typeName(t) + '</span>' +
            '<span class="tb-track"><i style="width:' + p + '%;background:' + (p>=85?"var(--ok)":p>=60?"var(--primary)":"var(--bad)") + '"></i></span>' +
            '<span class="tb-v">' + round1(b.got) + '/' + b.full + ' · ' + b.ok + '/' + b.n + '</span></div>';
        }).join("") +
      '</div>' +
    '</div>' +
    (pendingItems.length ? '<div class="card pad" style="margin-bottom:1rem;border-color:var(--warn)">' +
      '<h3 style="margin:0 0 .3rem;font-size:.95rem">✍️ 简答题人工批阅（' + pendingItems.length + ' 题）</h3>' +
      '<p class="hint" style="margin:0 0 .7rem">对照参考答案打分，保存后总分会自动重算。</p>' +
      pendingItems.map(x =>
        '<div class="grade-panel" style="margin-bottom:.6rem">' +
        '<div class="small"><b>第 ' + (x.i+1) + ' 题</b> · ' + plain(x.it.q.question, 60) + '</div>' +
        '<div class="small" style="margin-top:.3rem"><span class="muted">考生答案：</span>' + rich(x.it.userAnswer) + '</div>' +
        '<div class="small" style="margin-top:.2rem"><span class="muted">参考答案：</span>' + esc(displayAnswer(x.it.q)) + '</div>' +
        (x.it.q.explanation ? '<div class="small muted" style="margin-top:.2rem">解析：' + rich(x.it.q.explanation) + '</div>' : "") +
        '<div class="gp-opts"><input class="input" type="number" min="0" max="' + x.it.r.full + '" step="0.5" style="max-width:6.5rem;padding:.35rem .6rem" data-gi="' + x.i + '" value="0">' +
        '<button class="btn s ok" data-gs="' + x.i + '" data-v="full">满分 ' + x.it.r.full + '</button>' +
        '<button class="btn s" data-gs="' + x.i + '" data-v="half">半分 ' + round05(x.it.r.full/2) + '</button>' +
        '<button class="btn s d" data-gs="' + x.i + '" data-v="0">0 分</button>' +
        '<button class="btn s p" data-gok="' + x.i + '">保存该题</button></div></div>').join("") +
      '<div class="btn-group"><button class="btn p s" id="grade-all">全部按输入分数保存</button>' +
      '<button class="btn g s" id="grade-auto">全部按关键词自动批改</button></div>' +
      '</div>' : "") +
    '<div class="card" style="margin-bottom:1rem">' +
      '<div class="card-h"><h3>📖 答题详情</h3>' +
        '<div class="seg" id="rev-seg"><button data-f="all" class="' + (filter==="all"?"on":"") + '">全部 ' + rec.items.length + '</button>' +
        '<button data-f="wrong" class="' + (filter==="wrong"?"on":"") + '">答错 ' + rec.wrongCount + '</button>' +
        '<button data-f="right" class="' + (filter==="right"?"on":"") + '">答对 ' + rec.correctCount + '</button>' +
        '<button data-f="pending">待批阅 ' + rec.pending + '</button></div></div>' +
      '<div class="card-b" id="rev-list"></div>' +
    '</div>' +
    '<div class="card pad no-print"><div class="btn-group">' +
      '<button class="btn p" data-act="again">🔁 再做一次</button>' +
      '<button class="btn" data-act="wrongonly">🎯 只练本次错题</button>' +
      '<button class="btn g" data-act="allwrong">📕 去错题集</button>' +
      '<button class="btn d" data-act="del">删除本记录</button>' +
    '</div></div>';

  function paintRev(){
    const box = document.getElementById("rev-list");
    const list = rec.items.map((it,i) => ({it,i})).filter(x => {
      if(filter === "wrong") return x.it.r.correct === false;
      if(filter === "right") return x.it.r.correct === true;
      if(filter === "pending") return x.it.r.needManual;
      return true;
    });
    if(!list.length){ box.innerHTML = emptyBox("🎉","没有符合筛选的题目",""); return }
    box.innerHTML = list.map(x => {
      const it = x.it, r = it.r, q = it.q;
      const st = r.needManual ? '<span class="badge warn">待批阅</span>' : (r.correct ? '<span class="badge ok">✓ 正确</span>' : (r.partial ? '<span class="badge warn">◐ 部分正确</span>' : '<span class="badge bad">✗ 错误</span>'));
      let optsHTML = "";
      if(it.opts && it.opts.length){
        const ua = it.userAnswer;
        const selVals = q.type === "multi" ? (Array.isArray(ua) ? ua : []) : (ua ? [ua] : []);
        const rightVals = q.type === "judge" ? [normJudge(q.answer,true) ? "true" : "false"] : (lettersFromAnswer(q.answer, q.options||[])||"").split("");
        optsHTML = '<div class="opts" style="margin:.5rem 0">' + it.opts.map(o => {
          let c = "opt dis" + (q.type === "multi" ? " multi" : "");
          if(rightVals.includes(o.val)) c += " right";
          else if(selVals.includes(o.val)) c += " wrong";
          const mk = rightVals.includes(o.val) ? " ✅" : (selVals.includes(o.val) ? " ❌" : "");
          return '<div class="' + c + '"><span class="k">' + o.key + '</span><span class="ot">' + rich(o.text) + mk + '</span></div>';
        }).join("") + '</div>';
      }
      return '<div class="rev-item" data-r="' + x.i + '">' +
        '<div class="rev-h"><span class="caret">▶</span>' + st +
          '<span class="rh-q">第 ' + (x.i+1) + ' 题 · ' + plain(q.question, 50) + '</span>' +
          '<span class="badge gray">' + round1(r.got) + '/' + r.full + ' 分</span></div>' +
        '<div class="rev-b">' +
          '<div class="qmeta"><span class="badge ' + (q.type||"single") + '">' + typeName(q.type) + '</span>' +
            (q.tags||[]).map(t=>'<span class="tag">'+esc(t)+'</span>').join("") + '</div>' +
          '<div class="qtext">' + rich(q.question) + '</div>' + optsHTML +
          '<div class="explain ' + (r.correct ? "ok" : (r.needManual ? "" : "bad")) + '">' +
            '<div class="ans-line"><span class="you">你的答案：<b class="' + (r.correct ? "right-a" : "wrong-a") + '">' + rich(r.userDisplay || String(it.userAnswer||"")) + '</b></span>' +
            '<span class="right-a">参考答案：<b>' + esc(r.answerDisplay || displayAnswer(q)) + '</b></span></div>' +
            (r.note ? '<div class="small muted" style="margin-top:.3rem">' + esc(r.note) + '</div>' : "") +
            (q.explanation ? '<div style="margin-top:.45rem"><b>📖 解析</b>' + rich(q.explanation) + '</div>' : "") +
          '</div>' +
          '<div class="btn-group" style="margin-top:.6rem">' +
            '<button class="btn s g" data-addw="' + x.i + '">📕 加入错题集</button>' +
            '<button class="btn s" data-revai="' + x.i + '">🤖 AI 讲解</button>' +
            (r.correct === false ? '<button class="btn s" data-revanal="' + x.i + '">💡 分析错因</button>' : '') +
            (r.needManual ? '<button class="btn s p" data-tograde="' + x.i + '">✍️ 去批阅</button>' : "") +
          '</div>' +
        '</div></div>';
    }).join("");
    box.querySelectorAll(".rev-h").forEach(h => h.onclick = () => h.parentElement.classList.toggle("open"));
    box.querySelectorAll("[data-addw]").forEach(b => b.onclick = (e) => {
      e.stopPropagation();
      const it = rec.items[+b.dataset.addw];
      const isNew = addWrongItem(it.q, it.userAnswer, it.r, { paperId:rec.paperId, paperTitle:rec.paperTitle });
      saveDB(true); toast(isNew ? "已加入错题集" : "错题集已更新（错误次数 +1）","ok");
    });
    box.querySelectorAll("[data-revai]").forEach(b => b.onclick = (e) => {
      e.stopPropagation();
      const it = rec.items[+b.dataset.revai];
      openAIChat(stripDisplay(it.q), { userAnswer:it.userAnswer, label:"第 " + (+b.dataset.revai + 1) + " 题" });
    });
    box.querySelectorAll("[data-revanal]").forEach(b => b.onclick = (e) => {
      e.stopPropagation();
      const i = +b.dataset.revanal; const it = rec.items[i];
      const ref = (rec.source && Array.isArray(rec.source.questionRefs) && rec.source.questionRefs[i]) || qref(rec.paperId || "", it.q.id || "");
      openWrongAnalysisWeb(ref, stripDisplay(it.q), it.userAnswer, rec.id);
    });
    box.querySelectorAll("[data-tograde]").forEach(b => b.onclick = () => {
      const el = document.querySelector('[data-gi="' + b.dataset.tograde + '"]');
      if(el){ el.scrollIntoView({behavior:"smooth",block:"center"}); el.focus() } else toast("该题已批阅","ok");
    });
  }
  paintRev();
  document.querySelectorAll("#rev-seg [data-f]").forEach(b => b.onclick = () => {
    filter = b.dataset.f;
    document.querySelectorAll("#rev-seg [data-f]").forEach(x => x.classList.toggle("on", x === b));
    paintRev();
  });
  $view.querySelector("[data-back]").onclick = () => (params.live ? go("home") : go("records"));
  $view.querySelectorAll("[data-gs]").forEach(b => b.onclick = () => {
    const i = +b.dataset.gs, it = rec.items[i];
    const v = b.dataset.v === "full" ? it.r.full : (b.dataset.v === "half" ? round05(it.r.full/2) : 0);
    document.querySelector('[data-gi="' + i + '"]').value = v;
  });
  $view.querySelectorAll("[data-gok]").forEach(b => b.onclick = () => {
    const i = +b.dataset.gok;
    gradeManual(rec, i, document.querySelector('[data-gi="' + i + '"]').value);
    toast("第 " + (i+1) + " 题已批阅，总分 " + rec.gotScore + "/" + rec.fullScore,"ok");
    go("result", { id:rec.id });
  });
  const ga = document.getElementById("grade-all");
  if(ga) ga.onclick = async () => {
    rec.items.forEach((it,i) => {
      if(it.r.needManual){
        const inp = document.querySelector('[data-gi="' + i + '"]');
        gradeManual(rec, i, inp ? inp.value : 0);
      }
    });
    saveDB(true); toast("批阅完成，总分 " + rec.gotScore + "/" + rec.fullScore,"ok"); go("result",{id:rec.id});
  };
  const gau = document.getElementById("grade-auto");
  if(gau) gau.onclick = async () => {
    const ok = await confirmBox({ title:"改用自动批改", text:"将按「关键词命中率」为所有待批阅简答题打分，已人工打分的题目不受影响。继续？", okText:"自动批改" });
    if(!ok) return;
    rec.items.forEach((it,i) => {
      if(!it.r.needManual) return;
      const r = gradeOne(Object.assign({}, it.q, { type:"short_answer" }), it.userAnswer);
      const saveMode = cfg("grading.shortMode");
      setCfg("grading.shortMode","auto");
      const r2 = gradeOne(it.q, it.userAnswer);
      setCfg("grading.shortMode", saveMode);
      it.r = Object.assign(it.r, r2, { note:"关键词自动批改" });
    });
    recomputeRecord(rec); saveDB(true); toast("已自动批改，总分 " + rec.gotScore + "/" + rec.fullScore,"ok"); go("result",{id:rec.id});
  };
  $view.querySelectorAll("[data-act]").forEach(b => b.onclick = async () => {
    const a = b.dataset.act;
    if(a === "print") window.print();
    else if(a === "export"){
      download(safeName(rec.title || "成绩报告") + "_" + new Date(rec.endTime).toISOString().slice(0,10) + ".json",
        JSON.stringify(rec, null, 2), "application/json");
      toast("报告已导出","ok");
    } else if(a === "again"){
      const p = findPaper(rec.paperId);
      if(p) go("setup", { id:p.id, mode:rec.mode });
      else startQuiz({ paper:null, paperId:rec.paperId, questions:rec.items.map(x => Object.assign({}, x.q)), mode:rec.mode,
        title:rec.title, durationSec:rec.durationSec, shuffleOptions:false, layout:rec.mode==="exam"?"single":"all" });
    } else if(a === "wrongonly"){
      const bad = rec.items.filter(x => x.r.correct === false || (x.r.got < x.r.full && !x.r.correct));
      if(!bad.length){ toast("本次没有错题，太棒了 🎉","ok"); return }
      startFromWrong(bad.map(x => ({ question:x.q })), "practice", (rec.title||"") + " · 错题重做");
    } else if(a === "allwrong") go("wrong");
    else if(a === "del"){
      const ok = await confirmBox({ title:"删除记录", text:"确定删除这条成绩记录？", okText:"删除", danger:true });
      if(!ok) return;
      DB.records = DB.records.filter(r => r.id !== rec.id); saveDB(true); toast("已删除","ok"); go("records");
    }
  });
};
/* ========== 14. 错题集 ========== */
let WB = { paper:"all", type:"all", status:"unmastered", kw:"", sort:"last", selMode:false, sel:new Set() };
function wrongFiltered(){
  let list = DB.wrong.slice();
  if(WB.paper !== "all") list = list.filter(w => (w.paperTitle || "手动添加") === WB.paper);
  if(WB.type !== "all") list = list.filter(w => w.type === WB.type);
  if(WB.status === "unmastered") list = list.filter(w => !w.mastered);
  if(WB.status === "mastered") list = list.filter(w => w.mastered);
  if(WB.kw){
    const k = WB.kw.toLowerCase();
    list = list.filter(w => String(w.question.question).toLowerCase().includes(k) ||
      String(w.question.answer).toLowerCase().includes(k) || (w.question.tags||[]).some(t=>t.toLowerCase().includes(k)));
  }
  if(WB.sort === "count") list.sort((a,b) => (b.wrongCount||1) - (a.wrongCount||1));
  else if(WB.sort === "type") list.sort((a,b) => TYPE_ORDER.indexOf(a.type) - TYPE_ORDER.indexOf(b.type));
  else list.sort((a,b) => (b.lastAt||0) - (a.lastAt||0));
  return list;
}
ROUTES.wrong = function(){
  // 清掉已被删掉的勾选；错题集空了就退出批量模式。
  const aliveIds = new Set(DB.wrong.map(w => w.id));
  WB.sel = new Set([...WB.sel].filter(id => aliveIds.has(id)));
  if(!DB.wrong.length) WB.selMode = false;
  const papers = uniq(DB.wrong.map(w => w.paperTitle || "手动添加"));
  const list = wrongFiltered();
  const unmastered = DB.wrong.filter(w => !w.mastered).length;
  $view.innerHTML =
    '<div class="hero" style="margin-bottom:1rem">' +
      '<h2>📕 错题集</h2><p>答错自动归档，也可手动添加；支持错题重做与模拟考</p>' +
      '<div class="hs"><div><b>' + DB.wrong.length + '</b><span>错题总数</span></div>' +
      '<div><b>' + unmastered + '</b><span>未掌握</span></div>' +
      '<div><b>' + (DB.wrong.length - unmastered) + '</b><span>已掌握</span></div>' +
      '<div><b>' + list.length + '</b><span>当前筛选</span></div></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem">' +
      '<div class="switch-row" style="padding-top:0"><div class="sw-txt"><b>自动收录错题</b>' +
        '<span>开启后，练习 / 考试中答错的题目会自动进入错题集（总开关）</span></div>' +
        '<label class="switch"><input type="checkbox" id="wb-auto"' + (cfg("wrong.autoCollect") ? " checked" : "") + '><span class="sl"></span></label></div>' +
      '<div class="switch-row"><div class="sw-txt"><b>自动整理 / 去重</b>' +
        '<span>同一道题重复答错只累计错误次数，不产生重复条目</span></div>' +
        '<label class="switch"><input type="checkbox" id="wb-dedupe"' + (cfg("wrong.dedupe") !== false ? " checked" : "") + '><span class="sl"></span></label></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem">' +
      '<div class="toolbar" style="margin-bottom:.5rem">' +
        '<input class="input" id="wb-kw" placeholder="🔍 搜索题干 / 答案 / 标签" value="' + esc(WB.kw) + '" style="max-width:16rem">' +
        '<select class="select" id="wb-paper" style="max-width:13rem"><option value="all">全部试卷</option>' +
          papers.map(p => '<option value="' + esc(p) + '"' + (WB.paper===p?" selected":"") + '>' + esc(p) + '</option>').join("") + '</select>' +
      '</div>' +
      '<div class="filters"><span class="small muted" style="align-self:center">题型</span>' +
        '<span class="chip' + (WB.type==="all"?" on":"") + '" data-ty="all">全部</span>' +
        TYPE_ORDER.map(t => '<span class="chip' + (WB.type===t?" on":"") + '" data-ty="' + t + '">' + typeName(t) + '</span>').join("") + '</div>' +
      '<div class="filters"><span class="small muted" style="align-self:center">状态</span>' +
        '<span class="chip' + (WB.status==="all"?" on":"") + '" data-st="all">全部</span>' +
        '<span class="chip' + (WB.status==="unmastered"?" on":"") + '" data-st="unmastered">未掌握</span>' +
        '<span class="chip' + (WB.status==="mastered"?" on":"") + '" data-st="mastered">已掌握</span>' +
        '<span class="small muted" style="align-self:center;margin-left:.6rem">排序</span>' +
        '<span class="chip' + (WB.sort==="last"?" on":"") + '" data-so="last">最近错误</span>' +
        '<span class="chip' + (WB.sort==="count"?" on":"") + '" data-so="count">错误次数</span>' +
        '<span class="chip' + (WB.sort==="type"?" on":"") + '" data-so="type">按题型</span>' +
      '</div>' +
      '<div class="btn-group" style="margin-top:.6rem">' +
        '<button class="btn p s" id="wb-practice">✏️ 错题重做（练习）</button>' +
        '<button class="btn s" id="wb-exam">📝 错题模拟考</button>' +
        '<button class="btn g s" id="wb-add">➕ 手动添加</button>' +
        '<button class="btn g s" id="wb-master">✅ 当前筛选标记已掌握</button>' +
        '<button class="btn g s" id="wb-aian">🤖 批量 AI 分析（未掌握）</button>' +
        '<button class="btn g s" id="wb-exj">⬇️ 导出 JSON</button>' +
        '<button class="btn g s" id="wb-exc">⬇️ 导出 CSV</button>' +
        '<button class="btn d s" id="wb-clear">🗑 清空已掌握</button>' +
        '<button class="btn g s" id="wb-selmode">' + (WB.selMode ? "✖️ 退出批量" : "☑️ 批量管理") + '</button>' +
      '</div>' +
    '</div>' +
    (WB.selMode ?
      '<div class="card pad" style="margin-bottom:.9rem">' +
        '<div class="between" style="gap:.5rem;flex-wrap:wrap">' +
          '<span class="small muted">已勾选 <b id="wb-selcount">' + WB.sel.size + '</b> 道错题（切换筛选时保留）</span>' +
          '<div class="btn-group">' +
            '<button class="btn g s" id="wb-selall">全选当前筛选</button>' +
            '<button class="btn g s" id="wb-selclear">取消全选</button>' +
            '<button class="btn d s" id="wb-seldel">🗑 删除选中</button>' +
          '</div>' +
        '</div>' +
      '</div>' : '') +
    '<div id="wb-list"></div>';

  document.getElementById("wb-auto").onchange = e => { setCfg("wrong.autoCollect", e.target.checked); toast(e.target.checked ? "已开启错题自动收录" : "已关闭错题自动收录（仍可手动添加）", "ok") };
  document.getElementById("wb-dedupe").onchange = e => setCfg("wrong.dedupe", e.target.checked);
  const kw = document.getElementById("wb-kw");
  kw.oninput = () => { WB.kw = kw.value.trim(); paintList() };
  document.getElementById("wb-paper").onchange = e => { WB.paper = e.target.value; go("wrong") };
  $view.querySelectorAll("[data-ty]").forEach(c => c.onclick = () => { WB.type = c.dataset.ty; go("wrong") });
  $view.querySelectorAll("[data-st]").forEach(c => c.onclick = () => { WB.status = c.dataset.st; go("wrong") });
  $view.querySelectorAll("[data-so]").forEach(c => c.onclick = () => { WB.sort = c.dataset.so; go("wrong") });
  document.getElementById("wb-practice").onclick = () => startFromWrong(list, "practice", "错题重做");
  document.getElementById("wb-exam").onclick = () => startFromWrong(list, "exam", "错题模拟考");
  document.getElementById("wb-add").onclick = () => wrongEditor(null);
  document.getElementById("wb-master").onclick = async () => {
    if(!list.length){ toast("当前没有可标记的错题","warn"); return }
    const ok = await confirmBox({ title:"标记已掌握", text:"将当前筛选出的 " + list.length + " 道错题标记为「已掌握」，之后默认不再出现在列表中。继续？", okText:"标记" });
    if(!ok) return;
    list.forEach(w => { w.mastered = true; w.updatedAt = isoNow() }); saveDB(true); toast("已标记 " + list.length + " 题为已掌握","ok"); go("wrong");
  };
  document.getElementById("wb-clear").onclick = async () => {
    const n = DB.wrong.filter(w => w.mastered).length;
    if(!n){ toast("没有已掌握的错题","warn"); return }
    const ok = await confirmBox({ title:"清空已掌握", text:"将永久删除 " + n + " 道已标记「已掌握」的错题，确定？", okText:"清空", danger:true });
    if(!ok) return;
    DB.wrong = DB.wrong.filter(w => !w.mastered); saveDB(true); toast("已清空 " + n + " 条","ok"); go("wrong");
  };
  document.getElementById("wb-selmode").onclick = () => {
    WB.selMode = !WB.selMode;
    if(!WB.selMode) WB.sel.clear();
    go("wrong");
  };
  const selAllBtn = document.getElementById("wb-selall");
  if(selAllBtn){
    selAllBtn.onclick = () => { wrongFiltered().forEach(w => WB.sel.add(w.id)); paintList(); updateSelCount(); };
    document.getElementById("wb-selclear").onclick = () => { WB.sel.clear(); paintList(); updateSelCount(); };
    document.getElementById("wb-seldel").onclick = async () => {
      const ids = [...WB.sel].filter(id => aliveIds.has(id));
      if(!ids.length){ toast("请先勾选要删除的错题","warn"); return }
      const ok = await confirmBox({ title:"批量删除错题", text:"将永久删除选中的 " + ids.length + " 道错题，删除后无法恢复，确定？", okText:"删除", danger:true });
      if(!ok) return;
      const set = new Set(ids);
      DB.wrong = DB.wrong.filter(w => !set.has(w.id));
      saveDB(true);
      WB.sel.clear();
      if(!DB.wrong.length) WB.selMode = false;
      toast("已删除 " + ids.length + " 条错题","ok");
      go("wrong");
    };
  }
  document.getElementById("wb-aian").onclick = async () => {
    const btn = document.getElementById("wb-aian");
    const unmasteredList = list.filter(w => !w.mastered);
    if(!unmasteredList.length){ toast("当前筛选没有未掌握错题", "warn"); return }
    const targets = unmasteredList.filter(w => {
      const ref = qref(w.paperId || "", (w.question && w.question.id) || "");
      return !findAnalysisWeb(ref, stripDisplay(w.question || {}), w.userAnswer || "");
    });
    if(!targets.length){ toast("未掌握错题都已有 AI 分析，可在题卡上单独「重新分析」", "ok"); return }
    if(!(await vaultGetSecret("aiKey"))){ toast("请先在设置「密钥与保险库」保存 API Key", "warn"); go("settings"); return }
    if(!String(cfg("ai.model") || "").trim()){ toast("请先在设置选择模型", "warn"); go("settings"); return }
    const batch = targets.slice(0, 20);
    const ok = await confirmBox({ title:"批量 AI 分析", text:"将按顺序分析最多 20 道未掌握错题（本次 " + batch.length + " 道），题目、选项、标准答案与你的作答会发送到已配置的 AI 接口；已有分析会自动跳过，结果保存在本机。", okText:"开始分析" });
    if(!ok) return;
    let okN = 0, failN = 0; btn.disabled = true;
    for(let i = 0; i < batch.length; i++){
      const w = batch[i]; btn.textContent = "🤖 分析中 " + (i + 1) + "/" + batch.length;
      const ref = qref(w.paperId || "", (w.question && w.question.id) || "");
      try{ await analyzeWrongWeb(ref, stripDisplay(w.question || {}), w.userAnswer || "", "", false); okN++; }
      catch(e){ failN++; }
    }
    btn.disabled = false; btn.textContent = "🤖 批量 AI 分析（未掌握）";
    toast("AI 分析完成：成功 " + okN + " 道" + (failN ? "，失败 " + failN + " 道" : ""), failN ? "warn" : "ok", 4200);
    go("wrong");
  };
  document.getElementById("wb-exj").onclick = () => {
    download("错题集_" + new Date().toISOString().slice(0,10) + ".json",
      JSON.stringify({ papers:[{ title:"我的错题集", duration:Math.max(10, Math.ceil(list.length*1.5)), questions:list.map(w => w.question) }] }, null, 2), "application/json");
    toast("错题已导出为 JSON（可直接再导入）","ok");
  };
  document.getElementById("wb-exc").onclick = () => {
    const head = ["paper","paper_title","duration","id","type","question","options","answer","score","explanation","tags"];
    const cell = v => { const s = String(v ?? ""); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g,'""') + '"' : s };
    const lines = [head.join(",")];
    list.forEach(w => { const q = w.question;
      lines.push(["wrong", w.paperTitle || "错题集", 60, q.id, q.type, q.question, (q.options||[]).join(";"), q.answer, q.score, q.explanation||"", (q.tags||[]).join(";")].map(cell).join(",")) });
    download("错题集_" + new Date().toISOString().slice(0,10) + ".csv", "\uFEFF" + lines.join("\r\n") + "\r\n", "text/csv");
    toast("错题已导出为 CSV","ok");
  };
  function updateSelCount(){
    const c = document.getElementById("wb-selcount");
    if(c) c.textContent = String(WB.sel.size);
  }
  paintList();

  function paintList(){
    const box = document.getElementById("wb-list");
    const ls = wrongFiltered();
    if(!ls.length){
      box.innerHTML = '<div class="card">' + emptyBox("🎉", DB.wrong.length ? "当前筛选没有错题" : "错题集是空的",
        DB.wrong.length ? "换个筛选条件试试" : '做题答错会自动收录，也可以点「➕ 手动添加」',
        DB.wrong.length ? "" : '<button class="btn p" id="wb-add2">➕ 手动添加错题</button>') + '</div>';
      const b = document.getElementById("wb-add2"); if(b) b.onclick = () => wrongEditor(null);
      return;
    }
    box.innerHTML = ls.map(w => {
      const q = w.question;
      return '<div class="wb-item' + (w.mastered ? " mastered" : "") + (WB.selMode && WB.sel.has(w.id) ? " sel" : "") + '" data-w="' + w.id + '">' +
        '<div class="between" style="margin-bottom:.2rem">' +
          '<div class="row" style="gap:.35rem;flex-wrap:wrap">' +
          (WB.selMode ? '<button type="button" class="wbsel" data-sel aria-label="勾选这道错题">' + (WB.sel.has(w.id) ? "☑" : "☐") + '</button>' : '') +
          '<span class="badge ' + q.type + '">' + typeName(q.type) + '</span>' +
          (w.mastered ? '<span class="badge ok">已掌握</span>' : '<span class="badge bad">错 ' + (w.wrongCount||1) + ' 次</span>') +
          '<span class="tag">' + esc(w.paperTitle || "手动添加") + '</span>' +
          (q.tags||[]).map(t=>'<span class="tag">'+esc(t)+'</span>').join("") + '</div>' +
          '<span class="tiny dim nowrap">' + fmtDateShort(w.lastAt || w.firstAt) + '</span>' +
        '</div>' +
        '<div class="wb-q">' + rich(q.question) + '</div>' +
        (q.options && q.options.length ? '<div class="wb-opts">' + q.options.map((o,i) => LETTERS[i] + ". " + esc(o)).join("<br>") + '</div>' : "") +
        '<div class="wb-ans hidden" data-ans>' +
          '<div class="explain"><div class="ans-line">' +
          '<span class="right-a">正确答案：<b>' + esc(displayAnswer(q)) + '</b></span>' +
          (w.userAnswer ? '<span class="you">上次错误答案：<b class="wrong-a">' + esc(Array.isArray(w.userAnswer)?w.userAnswer.join("、"):String(w.userAnswer)) + '</b></span>' : "") +
          '</div>' + (q.explanation ? '<div style="margin-top:.4rem"><b>📖 解析</b>' + rich(q.explanation) + '</div>' : "") + '</div>' +
        '</div>' +
        '<div class="btn-group" style="margin-top:.6rem">' +
          '<button class="btn s g" data-toggle>👁 显示答案</button>' +
          '<button class="btn s p" data-retry>🔁 重做本题</button>' +
          '<button class="btn s" data-aiq>🤖 AI 讲解</button>' +
          '<button class="btn s" data-wai>💡 AI 分析</button>' +
          '<button class="btn s g" data-edit>✎ 编辑</button>' +
          '<button class="btn s ' + (w.mastered ? "" : "ok") + '" data-master>' + (w.mastered ? "↩ 标为未掌握" : "✅ 已掌握") + '</button>' +
          '<button class="btn s d" data-del>🗑</button>' +
        '</div></div>';
    }).join("");
    box.querySelectorAll(".wb-item").forEach(el => {
      const w = DB.wrong.find(x => x.id === el.dataset.w); if(!w) return;
      const selBtn = el.querySelector("[data-sel]");
      if(selBtn) selBtn.onclick = () => {
        if(WB.sel.has(w.id)) WB.sel.delete(w.id); else WB.sel.add(w.id);
        const on = WB.sel.has(w.id);
        el.classList.toggle("sel", on);
        selBtn.textContent = on ? "☑" : "☐";
        updateSelCount();
      };
      el.querySelector("[data-toggle]").onclick = (e) => {
        const a = el.querySelector("[data-ans]");
        const show = a.classList.toggle("hidden");
        e.target.textContent = show ? "👁 显示答案" : "🙈 隐藏答案";
      };
      el.querySelector("[data-retry]").onclick = () => retryOneWrong(w);
      el.querySelector("[data-aiq]").onclick = () => openAIChat(stripDisplay(q), { userAnswer:w.userAnswer, label:"错题" });
      el.querySelector("[data-wai]").onclick = () => openWrongAnalysisWeb(qref(w.paperId || "", q.id || ""), q, w.userAnswer, "");
      el.querySelector("[data-edit]").onclick = () => wrongEditor(w);
      el.querySelector("[data-master]").onclick = () => { w.mastered = !w.mastered; saveDB(true); toast(w.mastered ? "已标记为掌握 👍" : "已恢复为未掌握","ok"); go("wrong") };
      el.querySelector("[data-del]").onclick = async () => {
        const ok = await confirmBox({ title:"删除错题", text:"确定从错题集中删除这道题？", okText:"删除", danger:true });
        if(!ok) return; removeWrong(w.id); toast("已删除","ok"); go("wrong");
      };
    });
  }
};
function retryOneWrong(w){
  const q = Object.assign({}, w.question);
  const d = buildDisplayQ(q, false);
  let ans = q.type === "multi" ? [] : "";
  modal({
    title:"重做错题 · " + typeName(q.type), wide:true,
    body:'<div class="qmeta"><span class="badge ' + q.type + '">' + typeName(q.type) + '</span><span class="badge gray">' + q.score + ' 分</span>' +
      '<span class="badge bad">已错 ' + (w.wrongCount||1) + ' 次</span></div>' +
      '<div class="qtext">' + rich(q.question) + '</div><div id="rb"></div><div id="rr"></div>',
    footer:'<button class="btn g" data-close>关闭</button><button class="btn p" id="rok">提交答案</button>',
    onMount(root, close){
      const rb = root.querySelector("#rb");
      if(d._opts){
        rb.innerHTML = '<div class="opts">' + d._opts.map(o =>
          '<button type="button" class="opt' + (q.type==="multi"?" multi":"") + '" data-v="' + o.val + '"><span class="k">' + o.key + '</span><span class="ot">' + rich(o.text) + '</span></button>').join("") + '</div>';
        rb.querySelectorAll("[data-v]").forEach(b => b.onclick = () => {
          if(q.type === "multi"){
            const v = b.dataset.v;
            const i = ans.indexOf(v);
            if(i>=0) ans.splice(i,1); else ans.push(v);
            ans.sort();
            rb.querySelectorAll("[data-v]").forEach(x => x.classList.toggle("sel", ans.includes(x.dataset.v)));
          } else {
            ans = b.dataset.v;
            rb.querySelectorAll("[data-v]").forEach(x => x.classList.toggle("sel", x === b));
          }
        });
      } else if(q.type === "fill"){
        const n = blankCount(q);
        rb.innerHTML = '<div class="fill-group">' + Array.from({length:n},(_,k)=>'<div class="fg-row"><span class="fg-k">第 '+(k+1)+' 空</span><input class="fill-input" data-b="'+k+'" placeholder="请输入答案"></div>').join("") + '</div>';
      } else {
        rb.innerHTML = '<textarea class="textarea" id="ra" placeholder="请输入你的答案…" style="min-height:6rem"></textarea>';
      }
      root.querySelector("#rok").onclick = () => {
        let ua = ans;
        if(q.type === "fill"){
          const n = blankCount(q);
          const arr = Array.from(root.querySelectorAll("[data-b]")).map(i => i.value);
          ua = n === 1 ? arr[0] : arr;
        } else if(q.type === "short_answer") ua = root.querySelector("#ra").value;
        const r = gradeOne(q, ua);
        const rr = root.querySelector("#rr");
        rr.innerHTML = '<div class="explain ' + (r.correct ? "ok" : "bad") + '"><b>' + (r.correct ? "✅ 回答正确！" : "❌ 还是错了") + '（' + r.got + '/' + r.full + ' 分）</b>' +
          '<div class="ans-line"><span class="you">你的答案：<b>' + esc(r.userDisplay) + '</b></span><span class="right-a">正确答案：<b>' + esc(r.answerDisplay) + '</b></span></div>' +
          (q.explanation ? '<div style="margin-top:.4rem"><b>📖 解析</b>' + rich(q.explanation) + '</div>' : "") + '</div>';
        if(r.correct){
          w.mastered = true; w.lastAt = now(); w.updatedAt = isoNow();
          saveDB(true); toast("答对了，已标记为「已掌握」🎉","ok");
          setTimeout(() => { close(); if(CUR.route === "wrong") go("wrong") }, 1400);
        } else {
          w.wrongCount = (w.wrongCount||1) + 1; w.mastered = false; w.lastAt = now(); w.updatedAt = isoNow(); w.userAnswer = ua;
          saveDB(true);
        }
      };
    }
  });
}
function wrongEditor(w){
  const isNew = !w;
  const q = w ? Object.assign({}, w.question) : { type:"single", question:"", options:["","","",""], answer:"", score:5, explanation:"", tags:[] };
  modal({
    title:isNew ? "➕ 手动添加错题" : "✎ 编辑错题", wide:true,
    body:'<div class="field"><label class="label">题型</label><select class="select" id="we-type">' +
        TYPE_ORDER.map(t => '<option value="' + t + '"' + (q.type===t?" selected":"") + '>' + typeName(t) + '</option>').join("") + '</select></div>' +
      '<div class="field"><label class="label">题干<span class="req">*</span></label><textarea class="textarea" id="we-q" style="min-height:4rem">' + esc(q.question) + '</textarea>' +
        '<div class="hint">支持基础 HTML 标签与图片（如 &lt;img src="…"&gt;）、LaTeX 文本。</div></div>' +
      '<div id="we-opts"></div>' +
      '<div class="field"><label class="label">正确答案<span class="req">*</span></label><input class="input" id="we-ans" value="' + esc(q.answer) + '"><div class="hint" id="we-anshint"></div></div>' +
      '<div class="g2"><div class="field"><label class="label">分值</label><input class="input" type="number" id="we-score" min="0.5" step="0.5" value="' + (q.score||5) + '"></div>' +
      '<div class="field"><label class="label">标签</label><input class="input" id="we-tags" value="' + esc((q.tags||[]).join(",")) + '" placeholder="用逗号分隔"></div></div>' +
      '<div class="field"><label class="label">解析</label><textarea class="textarea" id="we-exp" style="min-height:3.5rem">' + esc(q.explanation||"") + '</textarea></div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="we-save">保存</button>',
    onMount(root, close){
      const tSel = root.querySelector("#we-type"), oBox = root.querySelector("#we-opts"), hint = root.querySelector("#we-anshint");
      function paintOpts(){
        const t = tSel.value;
        if(t === "single" || t === "multi"){
          const opts = (q.options && q.options.length ? q.options : ["","","",""]);
          oBox.innerHTML = '<div class="field"><label class="label">选项（至少 2 个）</label>' +
            opts.map((o,i) => '<div class="row" style="margin-bottom:.35rem"><span class="badge gray">' + LETTERS[i] + '</span>' +
              '<input class="input we-o" data-i="' + i + '" value="' + esc(o) + '" placeholder="选项内容">' +
              '<button class="btn-icon we-del" data-i="' + i + '" title="删除">🗑</button></div>').join("") +
            '<button class="btn s g" id="we-addopt">➕ 增加选项</button></div>';
          oBox.querySelector("#we-addopt").onclick = () => { collect(); q.options = q.options.concat([""]); paintOpts() };
          oBox.querySelectorAll(".we-del").forEach(b => b.onclick = () => { collect(); q.options.splice(+b.dataset.i,1); paintOpts() });
          hint.textContent = t === "single" ? "填单个字母，如 B；也可以直接填选项原文，系统会自动匹配。" : "填多个字母，如 ABD。";
        } else if(t === "judge"){
          oBox.innerHTML = "";
          hint.textContent = "填 true / false，也接受「对 / 错」「√ / ×」「T / F」「A / B」。";
        } else if(t === "fill"){
          oBox.innerHTML = "";
          hint.textContent = "单空多个可接受答案用 | 分隔（如「出栈|pop」）；多空用 || 分隔（如「答案1||答案2」）。";
        } else {
          oBox.innerHTML = "";
          hint.textContent = "填关键词，用 | 或 、 或 ; 分隔，按命中率自动给分；也可在设置中改为人工批阅。";
        }
      }
      function collect(){
        const t = tSel.value;
        q.type = t;
        q.question = root.querySelector("#we-q").value;
        q.answer = root.querySelector("#we-ans").value.trim();
        q.score = toNum(root.querySelector("#we-score").value, 5);
        q.explanation = root.querySelector("#we-exp").value.trim();
        q.tags = root.querySelector("#we-tags").value.split(/[,，;；]/).map(x=>x.trim()).filter(Boolean);
        if(t === "single" || t === "multi") q.options = Array.from(root.querySelectorAll(".we-o")).map(i => i.value.trim());
        else q.options = [];
      }
      tSel.onchange = () => { collect(); paintOpts() };
      paintOpts();
      root.querySelector("#we-save").onclick = () => {
        collect();
        const { q:nq, warns } = normQuestion(q, 0);
        if(!nq.question){ toast("题干不能为空","bad"); return }
        if(!nq.answer){ toast("请填写正确答案（否则无法批改）","bad"); return }
        if(warns.length && !confirm("提示：\n" + warns.join("\n") + "\n\n仍要保存吗？")) return;
        if(isNew){
          const key = wrongKey(nq, "");
          const ex = DB.wrong.find(x => x.key === key);
          const item = { id:uid("w"), key, paperId:"", paperTitle:"手动添加", type:nq.type, tags:nq.tags,
            question:nq, userAnswer:"", answer:nq.answer, got:0, full:nq.score,
            wrongCount:1, firstAt:now(), lastAt:now(), updatedAt:isoNow(), mastered:false, source:"manual" };
          if(ex) Object.assign(ex, { question:nq, answer:nq.answer, type:nq.type, tags:nq.tags });
          else DB.wrong.unshift(item);
        } else {
          w.question = nq; w.type = nq.type; w.tags = nq.tags; w.answer = nq.answer; w.full = nq.score;
          w.key = wrongKey(nq, w.paperId);
        }
        saveDB(true); close(); toast("已保存","ok"); go("wrong");
      };
    }
  });
}

/* ========== 15. 历史记录 ========== */
let REC = { mode:"all", kw:"" };
ROUTES.records = function(){
  let list = (DB.records || []).slice().reverse();
  if(REC.mode !== "all") list = list.filter(r => r.mode === REC.mode);
  if(REC.kw){ const k = REC.kw.toLowerCase(); list = list.filter(r => String(r.title||r.paperTitle).toLowerCase().includes(k)) }
  const st = bankStats();
  const uqVals = Object.values(DB.study.userQuestionStates || {});
  const favN = uqVals.filter(x => x && x.isFavorite).length;
  const noteN = uqVals.filter(x => x && String(x.note || "").trim()).length;
  const revN = Object.keys(DB.study.reviewStates || {}).length;
  const colN = activeCollections().length;
  $view.innerHTML =
    '<div class="section-title"><span class="bar"></span>做题记录 <span class="badge gray">' + (DB.records||[]).length + '</span>' +
      '<span class="grow"></span><button class="btn s g" id="rc-ex">⬇️ 导出全部</button>' +
      '<button class="btn s d" id="rc-clear">清空</button></div>' +
    '<div class="stat-grid" style="margin-bottom:.6rem">' +
      '<div class="stat p"><div class="stat-v">' + st.attempts + '</div><div class="stat-l">总做题次数</div></div>' +
      '<div class="stat"><div class="stat-v">' + st.avg + '%</div><div class="stat-l">平均得分率</div></div>' +
      '<div class="stat ok"><div class="stat-v">' + (DB.records||[]).filter(r=>r.fullScore && r.gotScore/r.fullScore>=0.6).length + '</div><div class="stat-l">及格次数</div></div>' +
      '<div class="stat warn"><div class="stat-v">' + st.wrong + '</div><div class="stat-l">错题本存量</div></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:.9rem"><div class="row" style="gap:.5rem;flex-wrap:wrap">' +
      '<button class="btn s p" id="rc-report">📊 学习报告</button>' +
      '<button class="btn s g" id="rc-knowledge">📚 知识点掌握</button>' +
      '<button class="btn s g" id="rc-check">🛠 数据检查</button>' +
      '<button class="btn s g" id="rc-backup">💾 完整备份</button></div></div>' +
    '<div class="stat-grid" style="margin-bottom:.9rem">' +
      '<div class="stat p"><div class="stat-v">' + favN + '</div><div class="stat-l">收藏</div></div>' +
      '<div class="stat"><div class="stat-v">' + noteN + '</div><div class="stat-l">有笔记</div></div>' +
      '<div class="stat warn"><div class="stat-v">' + revN + '</div><div class="stat-l">复习中</div></div>' +
      '<div class="stat ok"><div class="stat-v">' + colN + '</div><div class="stat-l">专题</div></div>' +
    '</div>' +
    '<div class="toolbar"><input class="input" id="rc-kw" placeholder="🔍 搜索试卷名" value="' + esc(REC.kw) + '" style="max-width:16rem">' +
      '<div class="seg" id="rc-seg"><button data-m="all" class="' + (REC.mode==="all"?"on":"") + '">全部</button>' +
      '<button data-m="practice" class="' + (REC.mode==="practice"?"on":"") + '">练习</button>' +
      '<button data-m="exam" class="' + (REC.mode==="exam"?"on":"") + '">考试</button></div></div>' +
    '<div class="card">' + (list.length ? '<div class="list">' + list.map(r => {
      const rate = r.fullScore ? Math.round(r.gotScore/r.fullScore*100) : 0;
      const col = rate>=85?"var(--ok)":rate>=60?"var(--primary)":"var(--bad)";
      return '<div class="li" data-r="' + r.id + '" style="cursor:pointer"><div class="li-main">' +
        '<div class="li-t">' + (r.mode==="exam"?"📝":"✏️") + ' ' + esc(r.title || r.paperTitle) + '</div>' +
        '<div class="li-s">' + fmtDate(r.endTime) + ' · ' + (r.items?r.items.length:0) + ' 题 · 用时 ' + fmtDurCn(r.usedSec||0) +
          (r.pending ? ' · <span style="color:var(--warn)">待批阅 ' + r.pending + '</span>' : "") +
          (r.tabSwitch ? ' · <span style="color:var(--bad)">切屏 ' + r.tabSwitch + '</span>' : "") + '</div></div>' +
        '<div class="li-act"><b style="color:' + col + ';font-size:1rem">' + round1(r.gotScore) + '</b>' +
        '<span class="dim small">/ ' + r.fullScore + '</span>' +
        '<span class="badge ' + (rate>=60?"ok":"bad") + '">' + rate + '%</span>' +
        '<button class="btn s g" data-open="' + r.id + '">报告</button></div></div>';
    }).join("") + '</div>' : emptyBox("📊","还没有做题记录",'去题库挑一套试卷开始吧','<button class="btn p" onclick="go(\'home\')">去题库</button>')) + '</div>';
  const kw = document.getElementById("rc-kw");
  kw.oninput = () => { REC.kw = kw.value.trim(); go("records") };
  $view.querySelectorAll("#rc-seg [data-m]").forEach(b => b.onclick = () => { REC.mode = b.dataset.m; go("records") });
  $view.querySelectorAll("[data-open]").forEach(b => b.onclick = e => { e.stopPropagation(); go("result",{id:b.dataset.open}) });
  $view.querySelectorAll(".li[data-r]").forEach(li => li.onclick = () => go("result",{id:li.dataset.r}));
  document.getElementById("rc-report").onclick = () => go("report");
  document.getElementById("rc-knowledge").onclick = () => go("knowledge");
  document.getElementById("rc-check").onclick = () => go("check");
  document.getElementById("rc-backup").onclick = () => go("backup");
  document.getElementById("rc-ex").onclick = () => {
    download("做题记录_" + new Date().toISOString().slice(0,10) + ".json", JSON.stringify(DB.records, null, 2), "application/json");
    toast("记录已导出","ok");
  };
  document.getElementById("rc-clear").onclick = async () => {
    const ok = await confirmBox({ title:"清空记录", text:"将删除全部 " + (DB.records||[]).length + " 条做题记录（不影响题库与错题集），确定？", okText:"清空", danger:true });
    if(!ok) return; DB.records = []; saveDB(true); toast("已清空","ok"); go("records");
  };
};

/* ========== 16. 设置 ========== */
function cfgRow(it){
  if(typeof it.when === "function" && !it.when()) return "";
  const v = cfg(it.path);
  if(it.kind === "switch")
    return '<div class="switch-row"><div class="sw-txt"><b>' + it.label + '</b>' + (it.desc ? '<span>' + it.desc + '</span>' : "") + '</div>' +
      '<label class="switch"><input type="checkbox" data-cfg="' + it.path + '" data-kind="switch"' + (v ? " checked" : "") + '><span class="sl"></span></label></div>';
  if(it.kind === "number")
    return '<div class="switch-row"><div class="sw-txt"><b>' + it.label + '</b>' + (it.desc ? '<span>' + it.desc + '</span>' : "") + '</div>' +
      '<input class="input" type="number" style="max-width:7rem" min="' + (it.min??0) + '" max="' + (it.max??9999) + '" step="' + (it.step??1) + '" value="' + (v ?? 0) + '" data-cfg="' + it.path + '" data-kind="number"></div>';
  if(it.kind === "select")
    return '<div class="switch-row"><div class="sw-txt"><b>' + it.label + '</b>' + (it.desc ? '<span>' + it.desc + '</span>' : "") + '</div>' +
      '<select class="select" style="max-width:12rem" data-cfg="' + it.path + '" data-kind="select">' +
      it.options.map(o => '<option value="' + o.v + '"' + (String(v)===String(o.v)?" selected":"") + '>' + o.t + '</option>').join("") + '</select></div>';
  if(it.kind === "text")
    return '<div class="switch-row"><div class="sw-txt"><b>' + it.label + '</b>' + (it.desc ? '<span>' + it.desc + '</span>' : "") + '</div>' +
      '<input class="input" type="text" style="max-width:16rem" placeholder="' + esc(it.ph || "") + '" value="' + esc(v ?? "") + '" data-cfg="' + it.path + '" data-kind="text"></div>';
  return "";
}
function bindCfg(root, after){
  root.querySelectorAll("[data-cfg]").forEach(el => {
    const p = el.dataset.cfg, k = el.dataset.kind;
    const h = () => {
      if(k === "switch") setCfg(p, el.checked);
      else if(k === "number") setCfg(p, toNum(el.value, 0));
      else setCfg(p, el.value);
      if(after) after(p, el);
    };
    el.onchange = h;
  });
}
function rerenderSettings(){
  const y = window.scrollY || document.documentElement.scrollTop || 0;
  const vy = $view.scrollTop || 0;
  ROUTES.settings();
  requestAnimationFrame(() => { $view.scrollTop = vy; window.scrollTo(0, y); });
}
ROUTES.settings = function(){
  const groups = [
    { t:"✏️ 练习模式", items:[
      { path:"practice.instantFeedback", kind:"switch", label:"即时判分", desc:"作答后立即显示对错、得分与解析；关闭则交卷后统一批改" },
      { path:"practice.showExplanation", kind:"switch", label:"显示解析", desc:"判分后展示题目解析与参考答案" },
      { path:"practice.autoCollectWrong", kind:"switch", label:"练习答错自动收录", desc:"受「错题集 · 自动收录」总开关控制" },
      { path:"practice.allowRetry", kind:"switch", label:"允许重做本题", desc:"判分后可重置本题重新作答" },
      { path:"practice.shuffleQuestions", kind:"switch", label:"默认打乱题序", desc:"每次练习随机排列题目" },
      { path:"practice.shuffleOptions", kind:"switch", label:"默认打乱选项", desc:"每次练习随机排列 A/B/C/D" },
      { path:"practice.layout", kind:"select", label:"默认页面布局", desc:"整卷模式一屏多题，单题模式一屏一题", options:[{v:"all",t:"整卷模式"},{v:"single",t:"单题模式"}] },
      { path:"practice.useTimer", kind:"switch", label:"练习也计时", desc:"开启后练习模式同样显示倒计时（时长取试卷设置）" }
    ]},
    { t:"📝 考试模式", items:[
      { path:"exam.duration", kind:"number", label:"默认考试时长（分钟）", desc:"试卷未指定时长时使用；1-600", min:1, max:600 },
      { path:"exam.warnMinutes", kind:"number", label:"剩余几分钟变色提醒", desc:"倒计时进入该阈值后变黄，最后 1 分钟变红闪烁", min:1, max:60 },
      { path:"exam.autoSubmitOnTimeout", kind:"switch", label:"时间到自动交卷", desc:"倒计时归零立即提交并批改" },
      { path:"exam.shuffleQuestions", kind:"switch", label:"默认题目乱序", desc:"每次考试打乱题目顺序" },
      { path:"exam.shuffleOptions", kind:"switch", label:"默认选项乱序", desc:"打乱选项顺序，防作弊" },
      { path:"exam.layout", kind:"select", label:"考试页面布局", desc:"学习通同款单题模式便于聚焦", options:[{v:"single",t:"单题模式"},{v:"all",t:"整卷模式"}] },
      { path:"exam.notice", kind:"switch", label:"考前须知", desc:"开考前弹出考试规则确认页" },
      { path:"exam.confirmSubmit", kind:"switch", label:"交卷二次确认", desc:"交卷前显示已答 / 未答 / 标记统计" },
      { path:"exam.showProgress", kind:"switch", label:"顶栏显示进度条", desc:"实时显示答题完成比例" },
      { path:"exam.showNav", kind:"switch", label:"显示答题卡", desc:"侧栏 / 抽屉题号导航，可快速跳转" }
    ]},
    { t:"🛡 考场防作弊（学习通同款）", items:[
      { path:"exam.detectSwitch", kind:"switch", label:"切屏 / 离开页面检测", desc:"切换标签页、最小化、窗口失焦都会被记录" },
      { path:"exam.tabSwitchLimit", kind:"number", label:"切屏次数上限", desc:"超过上限后按下方动作处理", min:1, max:99 },
      { path:"exam.tabSwitchAction", kind:"select", label:"超限动作", desc:"提醒=弹窗警告并记录；强制交卷=立即结束考试", options:[{v:"remind",t:"警告并记录"},{v:"force",t:"强制交卷"}] },
      { path:"exam.disableCopy", kind:"switch", label:"禁止复制 / 粘贴 / 剪切", desc:"同时拦截 Ctrl+C / V / X / A / P / U，并记录违规次数" },
      { path:"exam.disableRightClick", kind:"switch", label:"禁用右键菜单", desc:"考试期间屏蔽右键" },
      { path:"exam.resumeEnabled", kind:"switch", label:"断点续考", desc:"刷新或误关页面后可恢复答题进度与剩余时间" }
    ]},
    { t:"⚖️ 自动批改规则", items:[
      { path:"grading.fillIgnoreCase", kind:"switch", label:"填空题忽略大小写", desc:"ABC 与 abc 视为相同" },
      { path:"grading.fillIgnoreSpace", kind:"switch", label:"填空题忽略空格", desc:"「log2 n」与「log2n」视为相同" },
      { path:"grading.fillFullWidth", kind:"switch", label:"填空题全角转半角", desc:"「ＡＢＣ１２３」与「ABC123」视为相同" },
      { path:"grading.fillPartialScore", kind:"switch", label:"填空题多空部分给分", desc:"关闭后必须全空正确才得分" },
      { path:"grading.fillLoose", kind:"switch", label:"填空题宽松匹配", desc:"考生答案包含标准答案即算对（适合带单位的填空）" },
      { path:"grading.multiPartialScore", kind:"switch", label:"多选题漏选得半分", desc:"学习通规则：全对满分，漏选且无错选得一半分，错选 0 分" },
      { path:"grading.judgeAcceptAB", kind:"switch", label:"判断题接受 A/B 作答", desc:"A=正确，B=错误" },
      { path:"grading.shortMode", kind:"select", label:"简答题批改方式", desc:"自动=关键词命中给分；人工=交卷后手动打分", options:[{v:"auto",t:"关键词自动批改"},{v:"manual",t:"人工批阅"}] },
      { path:"grading.shortGiveMode", kind:"select", label:"简答题给分方式", desc:"按比例=命中 60% 给 60% 分；达标制=达到阈值给满分，否则 0 分", options:[{v:"ratio",t:"按命中比例给分"},{v:"threshold",t:"达标给满分"}] },
      { path:"grading.shortPassRatio", kind:"number", label:"简答题达标比例（%）", desc:"仅「达标给满分」模式生效", min:10, max:100, step:5 },
      { path:"grading.keywordSplit", kind:"select", label:"简答题关键词拆分", desc:"auto=先按 | ; 、 换行拆，无则按逗号拆", options:[{v:"auto",t:"自动"},{v:"pipe",t:"仅按 | 或 ;"},{v:"sentence",t:"按句子（; 或换行）"}] },
      { path:"grading.aiFill", kind:"switch", label:"填空题 AI 批改", desc:"本地匹配判错时，交给 AI 判断「意思对不对」，需要先配好 AI 讲解的接口与密钥" },
      { path:"grading.aiShort", kind:"switch", label:"大题 AI 批改", desc:"简答题按要点给分，AI 会判断有没有答到关键点（交卷时逐题复核，会消耗调用）" },
      { path:"grading.aiReviewMode", kind:"select", label:"AI 复核范围", desc:"仅救回=只复核机器判错的题，省额度；全部=每道填空/大题都交给 AI 判", options:[{v:"rescue",t:"仅复核判错的题"},{v:"always",t:"全部交 AI 判定"}] }
    ]},
    { t:"📕 错题集", items:[
      { path:"wrong.autoCollect", kind:"switch", label:"自动收录错题（总开关）", desc:"关闭后仅保留手动添加" },
      { path:"wrong.dedupe", kind:"switch", label:"同题去重", desc:"重复答错只累加错误次数" },
      { path:"wrong.maxItems", kind:"number", label:"错题集最大条数", desc:"超出后自动淘汰最早的条目", min:50, max:5000, step:50 }
    ]},
    { t:"☁️ 云同步（网站后端 / iCloud / WebDAV）", items:[
      { path:"sync.enabled", kind:"switch", label:"启用云同步", desc:"开关只管自动上传；手动「上传同步 / 下载合并」始终可用" },
      { path:"sync.provider", kind:"select", label:"同步方式", desc:"网站后端 = 保存在本站服务器（部署版默认，打开页面自动拉取、改动自动上传）；iCloud = 系统云盘（苹果生态，需应用版或桌面 Chrome/Edge 授权文件夹）；WebDAV = 自己的服务器（坚果云 / Nextcloud / 群晖等）", options:[{v:"server",t:"网站后端（本站存储）"},{v:"icloud",t:"iCloud 云盘"},{v:"webdav",t:"WebDAV 服务器"}] },
      { path:"sync.mode", kind:"select", when:function(){ return syncProvider() === "icloud"; }, label:"iCloud 运行形态", desc:"自动 = 检测环境自选：应用内 iCloud（iOS 应用）→ iCloud 云盘文件夹（电脑浏览器）→ 文件导入导出（兜底）", options:[{v:"auto",t:"自动识别（推荐）"},{v:"app",t:"应用内 iCloud（iOS 应用）"},{v:"dir",t:"iCloud 云盘文件夹（电脑浏览器）"},{v:"file",t:"文件导入导出（手动）"}] },
      { path:"sync.root", kind:"text", when:function(){ return syncProvider() === "icloud"; }, label:"iCloud 文件夹名", desc:"在 iCloud 云盘根目录下自动创建，内含 papers/ 与 wrong/（含 by-type/）分类子目录", ph:"智阅题库" },
      { path:"sync.davBase", kind:"text", when:function(){ return syncProvider() === "webdav"; }, label:"WebDAV 地址", desc:"填到站点根或 dav 目录，例：https://dav.jianguoyun.com/dav 、https://your-nas:5006 ；不带结尾斜杠也行", ph:"https://dav.jianguoyun.com/dav" },
      { path:"sync.davUser", kind:"text", when:function(){ return syncProvider() === "webdav"; }, label:"WebDAV 账号", desc:"坚果云填登录邮箱；群晖 / Nextcloud 填用户名", ph:"you@example.com" },
      { path:"sync.davRoot", kind:"text", when:function(){ return syncProvider() === "webdav"; }, label:"WebDAV 远端目录", desc:"不填默认 zhiyue-tiku；坚果云需先在「我的文件」里建同名文件夹", ph:"zhiyue-tiku" },
      { path:"sync.davProxy", kind:"text", when:function(){ return syncProvider() === "webdav"; }, label:"CORS 中转地址（可选）", desc:"部署版会自动经本站后端同源转发 WebDAV 请求，一般留空即可；仅当本地双击打开网页或自建中转时填写：含 {url} 会替换成编码后的目标地址，否则当作前缀拼接", ph:"https://你的worker.workers.dev/?url={url}" },
      { path:"sync.auto", kind:"switch", label:"改动后自动上传", desc:"错题集 / 试卷变化后延迟 8 秒自动增量上传" }
    ]},
    { t:"🤖 AI 讲解", items:[
      { path:"ai.format", kind:"select", label:"API 格式", desc:"通用兼容=OpenAI 格式；qwen=DashScope 原生；deepseek=DeepSeek 官方", options:[{v:"openai",t:"通用兼容（OpenAI 格式）"},{v:"qwen",t:"qwen（DashScope 原生）"},{v:"deepseek",t:"deepseek"}] },
      { path:"ai.base", kind:"text", label:"Base URL（留空用默认）", desc:"默认：兼容 https://api.openai.com/v1；qwen https://dashscope.aliyuncs.com/api/v1；deepseek https://api.deepseek.com/v1；可填自建中转解决跨域", ph:"留空使用默认地址" },
      { path:"ai.temperature", kind:"number", label:"温度 temperature", desc:"0 更严谨，1 更发散", min:0, max:2, step:0.1 },
      { path:"ai.system", kind:"text", label:"系统人设提示词", desc:"AI 老师的角色与讲解风格" }
    ]}
  ];
  $view.innerHTML =
    '<div class="section-title"><span class="bar"></span>设置</div>' +
    '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .6rem;font-size:.95rem">📚 学习与复习</h3>' +
      '<div class="btn-group">' +
        '<button class="btn s g" id="set-plan">🎯 每日学习计划</button>' +
        '<button class="btn s g" id="set-review">🔁 复习中心</button>' +
        '<button class="btn s g" id="set-cols">📁 专题夹</button>' +
        '<button class="btn s g" id="set-builder">🧩 专项练习</button>' +
      '</div>' +
      '<div class="switch-row" style="margin-top:.6rem"><div class="sw-txt"><b>保存最近搜索</b><span>只保存在本机，可随时关闭</span></div>' +
      '<label class="switch"><input type="checkbox" id="set-sh"' + (cfg("studySearchHistory") !== false ? " checked" : "") + '><span class="sl"></span></label></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .6rem;font-size:.95rem">🗂 数据、备考与系统</h3>' +
      '<div class="btn-group">' +
        '<button class="btn s g" id="set-backup">💾 完整备份与资源</button>' +
        '<button class="btn s g" id="set-check">🛠 数据检查与去重</button>' +
        '<button class="btn s g" id="set-knowledge">📚 知识点管理</button>' +
        '<button class="btn s g" id="set-report">📊 学习报告</button>' +
        '<button class="btn s g" id="set-exams">📅 考试与备考计划</button>' +
        '<button class="btn s g" id="set-importdoc">📄 文档导入</button>' +
        '<button class="btn s g" id="set-notify">🔔 提醒 / PWA / 快捷键</button>' +
      '</div>' +
      '<div class="switch-row" style="margin-top:.6rem"><div class="sw-txt"><b>AI 错题分析发送历史作答摘要</b><span>关闭时只发送当前题目、标准答案与你的作答</span></div>' +
      '<label class="switch"><input type="checkbox" id="set-aihistory"' + (cfg("ai.shareHistory") === true ? " checked" : "") + '><span class="sl"></span></label></div>' +
    '</div>' +
    '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .7rem;font-size:.95rem">🎨 外观主题</h3>' +
      '<div class="theme-grid">' + THEMES.map(t =>
        '<button class="theme-btn' + (S().theme===t.id?" on":"") + '" data-th="' + t.id + '"><span class="sw">' +
        t.c.map(c => '<i style="background:' + c + '"></i>').join("") + '</span><span>' + t.name + '</span></button>').join("") + '</div>' +
      '<div class="switch-row" style="margin-top:.8rem"><div class="sw-txt"><b>字号</b><span>当前 ' + (S().fontSize||16) + 'px，适配手机 / 平板 / 电脑</span></div>' +
      '<input type="range" id="fs" min="13" max="21" step="1" value="' + (S().fontSize||16) + '" style="width:9rem"></div>' +
      '<div class="switch-row"><div class="sw-txt"><b>减弱动画</b><span>降低过渡与闪烁效果</span></div>' +
      '<label class="switch"><input type="checkbox" id="rm"' + (S().reduceMotion?" checked":"") + '><span class="sl"></span></label></div>' +
    '</div>' +
    groups.map(g => '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .3rem;font-size:.95rem">' + g.t + '</h3>' +
      g.items.map(cfgRow).join("") + '</div>').join("") +
    syncCardHTML() +
    vaultCardHTML() +
    '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .7rem;font-size:.95rem">💾 数据管理</h3>' +
      '<div class="alert info"><span class="ai">ℹ️</span><div>所有<b>设置项</b>修改后即时自动保存到本机（localStorage），下次打开自动恢复；也可用「导出设置 / 导入设置」做文件级备份迁移（不含任何密钥）。</div></div>' +
      '<div class="alert info"><span class="ai">ℹ️</span><div>所有数据仅保存在<b>本机浏览器 localStorage</b>（不上传服务器）。当前占用约 <b>' +
        Math.round(((store.get(KEY.db)||"").length)/1024) + ' KB</b>；存储上限约 5 MB，建议定期导出备份。换设备 / 换浏览器请用「导出备份 → 恢复备份」。</div></div>' +
      '<div class="btn-group">' +
      '<button class="btn p" id="d-ex">⬇️ 导出全量备份</button>' +
      '<button class="btn" id="d-im">♻️ 恢复备份</button>' +
      '<button class="btn g" id="d-exq">⬇️ 导出全部题库</button>' +
      '<button class="btn g" id="d-help">📖 题目格式说明</button>' +
      '<button class="btn" id="d-exs">⬇️ 导出设置</button>' +
      '<button class="btn" id="d-ims">♻️ 导入设置</button>' +
      '<button class="btn" id="d-aichat">🧹 清空 AI 对话记录</button>' +
      '<button class="btn d" id="d-clear">🗑 清空全部数据</button>' +
      '</div></div>' +
    '<div class="card pad" style="margin-bottom:2rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">ℹ️ 关于</h3>' +
      '<p class="small muted" style="margin:0;line-height:1.9">智阅题库 · 纯前端自动批改刷题系统 1.0.2<br>' +
      '单文件 HTML，无需联网、无需安装；支持手机 / 平板 / 电脑自适应；含练习、考试双模式、错题集与成绩报告。<br>' +
      '1.0.2 新增：12 套配色主题、AI 讲解会话按题记忆、填空 / 大题可选 AI 复核判分。<br>' +
      '快捷键：答题时 <span class="kbd">A</span>-<span class="kbd">H</span> 选选项，<span class="kbd">←</span><span class="kbd">→</span> 翻题，<span class="kbd">Esc</span> 关闭弹窗。</p></div>';

  $view.querySelectorAll("[data-th]").forEach(b => b.onclick = () => {
    setCfg("theme", b.dataset.th); applyTheme();
    $view.querySelectorAll("[data-th]").forEach(x => x.classList.toggle("on", x.dataset.th === b.dataset.th));
  });
  const fs = document.getElementById("fs");
  fs.oninput = () => { setCfg("fontSize", fs.value); applyTheme(); fs.previousElementSibling && 0;
    document.querySelector("#fs").parentElement.querySelector(".sw-txt span").textContent = "当前 " + fs.value + "px，适配手机 / 平板 / 电脑"; };
  document.getElementById("rm").onchange = e => { setCfg("reduceMotion", e.target.checked); applyTheme() };
  document.getElementById("set-plan").onclick = () => go("plan");
  document.getElementById("set-review").onclick = () => go("review");
  document.getElementById("set-cols").onclick = () => go("collections");
  document.getElementById("set-builder").onclick = () => go("builder");
  document.getElementById("set-sh").onchange = e => { setCfg("studySearchHistory", e.target.checked); toast(e.target.checked ? "已开启最近搜索" : "已关闭最近搜索", "ok") };
  document.getElementById("set-backup").onclick = () => go("backup");
  document.getElementById("set-check").onclick = () => go("check");
  document.getElementById("set-knowledge").onclick = () => go("knowledge");
  document.getElementById("set-report").onclick = () => go("report");
  document.getElementById("set-exams").onclick = () => go("exams");
  document.getElementById("set-importdoc").onclick = () => go("importdoc");
  document.getElementById("set-notify").onclick = () => go("notify");
  document.getElementById("set-aihistory").onchange = e => { setCfg("ai.shareHistory", e.target.checked); toast(e.target.checked ? "AI 错题分析将包含历史作答摘要" : "AI 错题分析只发送当前题目与作答", "ok") };
  $view.querySelectorAll(".card.pad").forEach(c => bindCfg(c, p => { if(p.indexOf("sync.") === 0 || p === "theme") rerenderSettings(); }));
  bindSyncCard();
  bindVaultCard();
  document.getElementById("d-exs").onclick = () => { download("智阅题库设置_" + new Date().toISOString().slice(0,10) + ".json", JSON.stringify({ app:"zhiyue-settings", settings:S() }, null, 2), "application/json"); toast("设置已导出（不含任何密钥）","ok"); };
  document.getElementById("d-ims").onclick = () => {
    const inp = document.createElement("input"); inp.type = "file"; inp.accept = ".json,application/json";
    inp.onchange = async () => { const f = inp.files && inp.files[0]; if(!f) return;
      const fr = await readTextFile(f);
      try{ const j = JSON.parse(fr.text); const src = j && j.settings ? j.settings : j;
        if(!src || typeof src !== "object") throw new Error("缺少 settings 字段");
        DB.settings = mergeDeep(clone(DEFAULT_SETTINGS), src); saveDB(true); applyTheme(); toast("设置已导入并保存","ok"); go("settings");
      }catch(e){ toast("设置导入失败：" + e.message, "bad", 3600); }
    };
    inp.click();
  };
  document.getElementById("d-ex").onclick = () => {
    download("智阅题库备份_" + new Date().toISOString().slice(0,10) + ".json", JSON.stringify(DB, null, 2), "application/json");
    toast("已导出全量备份","ok");
  };
  document.getElementById("d-im").onclick = restoreBackup;
  document.getElementById("d-exq").onclick = () => {
    download("全部题库_" + new Date().toISOString().slice(0,10) + ".json",
      JSON.stringify({ papers:DB.papers.map(p => ({ title:p.title, duration:p.duration, totalScore:p.totalScore, description:p.description, questions:p.questions })) }, null, 2), "application/json");
    toast("题库已导出（" + DB.papers.length + " 套试卷）","ok");
  };
  document.getElementById("d-help").onclick = showFormatHelp;
  document.getElementById("d-aichat").onclick = async () => {
    const n = Object.keys(aiChatStore()).length;
    if(!n){ toast("当前没有保存的 AI 对话", "warn", 2200); return }
    const ok = await confirmBox({ title:"清空 AI 对话记录", text:"将删除全部 " + n + " 组题目对话（不影响题库、错题与设置）。", okText:"清空", danger:true });
    if(!ok) return;
    DB.chats = {}; saveDB(true); toast("已清空 " + n + " 组对话", "ok");
  };
  document.getElementById("d-clear").onclick = async () => {
    const ok = await confirmBox({ title:"清空全部数据", text:"将删除所有试卷、错题、做题记录与设置，恢复为初始状态。此操作不可撤销，建议先导出备份。", okText:"我已备份，清空", danger:true });
    if(!ok) return;
    DB = defaultDB(); saveDB(true); applyTheme(); toast("已清空全部数据","ok"); go("home");
  };
};

/* ========== 17. 手动编辑试卷 / 题目 ========== */
function paperEditor(p){
  const isNew = !p;
  modal({
    title:isNew ? "✏️ 新建试卷" : "✎ 编辑试卷信息",
    body:'<div class="field"><label class="label">试卷名称<span class="req">*</span></label><input class="input" id="pe-t" value="' + esc(p ? p.title : "") + '" placeholder="如：高等数学第一章测验"></div>' +
      '<div class="g2"><div class="field"><label class="label">考试时长（分钟）</label><input class="input" type="number" id="pe-d" min="1" max="600" value="' + (p ? p.duration : 60) + '"></div>' +
      '<div class="field"><label class="label">满分（留空自动计算）</label><input class="input" type="number" id="pe-s" min="0" step="0.5" value="' + (p ? (p.totalScore||"") : "") + '"></div></div>' +
      '<div class="field"><label class="label">试卷说明</label><textarea class="textarea" id="pe-desc" style="min-height:3.5rem">' + esc(p ? p.description||"" : "") + '</textarea></div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="pe-ok">保存</button>',
    onMount(root, close){
      root.querySelector("#pe-ok").onclick = () => {
        const t = root.querySelector("#pe-t").value.trim();
        if(!t){ toast("请填写试卷名称","bad"); return }
        if(isNew){
          const np = { id:uid("paper"), title:t, duration:clamp(toNum(root.querySelector("#pe-d").value,60),1,600),
            totalScore:toNum(root.querySelector("#pe-s").value,0), description:root.querySelector("#pe-desc").value.trim(),
            createdAt:now(), source:"手动创建", questions:[] };
          DB.papers.push(np); saveDB(true); close(); toast("试卷已创建，接着添加题目吧","ok");
          go("detail", { id:np.id });
          setTimeout(() => questionEditor(np, -1), 400);
        } else {
          p.title = t; p.duration = clamp(toNum(root.querySelector("#pe-d").value,60),1,600);
          const ts = toNum(root.querySelector("#pe-s").value, 0);
          p.totalScore = ts > 0 ? ts : sum(p.questions.map(q=>q.score));
          p.description = root.querySelector("#pe-desc").value.trim();
          saveDB(true); close(); toast("已保存","ok"); go("detail",{id:p.id});
        }
      };
    }
  });
}
function questionEditor(p, idx){
  const isNew = idx < 0;
  const q = isNew ? { type:"single", question:"", options:["","","",""], answer:"", score:5, explanation:"", tags:[] } : Object.assign({}, p.questions[idx]);
  modal({
    title:(isNew ? "➕ 添加题目" : "✎ 编辑题目") + " · " + esc(p.title), wide:true,
    body:'<div class="field"><label class="label">题型</label><select class="select" id="qe-type">' +
        TYPE_ORDER.map(t => '<option value="' + t + '"' + (q.type===t?" selected":"") + '>' + typeName(t) + '</option>').join("") + '</select></div>' +
      '<div class="field"><label class="label">题干<span class="req">*</span></label><textarea class="textarea" id="qe-q" style="min-height:4.5rem">' + esc(q.question||"") + '</textarea>' +
      '<div class="hint">填空题请用 ___ 标出空格位置；支持 &lt;b&gt;、&lt;img&gt; 等基础 HTML。</div></div>' +
      '<div id="qe-opts"></div>' +
      '<div class="field"><label class="label">正确答案<span class="req">*</span></label><input class="input" id="qe-ans" value="' + esc(q.answer||"") + '"><div class="hint" id="qe-hint"></div></div>' +
      '<div class="g2"><div class="field"><label class="label">分值</label><input class="input" type="number" id="qe-score" min="0.5" step="0.5" value="' + (q.score||5) + '"></div>' +
      '<div class="field"><label class="label">标签（逗号分隔）</label><input class="input" id="qe-tags" value="' + esc((q.tags||[]).join(",")) + '"></div></div>' +
      '<div class="field"><label class="label">解析</label><textarea class="textarea" id="qe-exp" style="min-height:3.5rem">' + esc(q.explanation||"") + '</textarea></div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="qe-save">保存题目</button>',
    onMount(root, close){
      const tSel = root.querySelector("#qe-type"), oBox = root.querySelector("#qe-opts"), hint = root.querySelector("#qe-hint");
      function collect(){
        q.type = tSel.value;
        q.question = root.querySelector("#qe-q").value;
        q.answer = root.querySelector("#qe-ans").value.trim();
        q.score = toNum(root.querySelector("#qe-score").value, 5);
        q.explanation = root.querySelector("#qe-exp").value.trim();
        q.tags = root.querySelector("#qe-tags").value.split(/[,，;；]/).map(x=>x.trim()).filter(Boolean);
        if(q.type === "single" || q.type === "multi") q.options = Array.from(root.querySelectorAll(".qe-o")).map(i => i.value.trim());
        else q.options = [];
      }
      function paint(){
        const t = tSel.value;
        if(t === "single" || t === "multi"){
          const opts = (q.options && q.options.length >= 2) ? q.options : ["","","",""];
          oBox.innerHTML = '<div class="field"><label class="label">选项（至少 2 个，留空的会自动忽略）</label>' +
            opts.map((o,i) => '<div class="row" style="margin-bottom:.35rem"><span class="badge gray">' + LETTERS[i] + '</span>' +
              '<input class="input qe-o" value="' + esc(o) + '" placeholder="选项内容">' +
              '<button class="btn-icon qe-del" data-i="' + i + '" title="删除该选项">🗑</button></div>').join("") +
            '<button class="btn s g" id="qe-add">➕ 增加选项</button></div>';
          root.querySelector("#qe-add").onclick = () => { collect(); q.options = q.options.concat([""]); paint() };
          oBox.querySelectorAll(".qe-del").forEach(b => b.onclick = () => { collect(); q.options.splice(+b.dataset.i,1); paint() });
          hint.textContent = t === "single" ? "填字母（如 B）或直接填选项原文，系统自动匹配。" : "填多个字母，如 ABD（顺序不限）。";
        } else { oBox.innerHTML = "";
          hint.textContent = t === "judge" ? "true / false，也接受「对 / 错」「√ / ×」「T / F」「A / B」。"
            : t === "fill" ? "多个可接受答案用 | 分隔；多空用 || 分隔，如「答案1||答案2」。"
            : "填关键词，用 | 或 、 或 ; 分隔，按命中率给分。";
        }
      }
      tSel.onchange = () => { collect(); paint() };
      paint();
      root.querySelector("#qe-save").onclick = () => {
        collect();
        const { q:nq, warns } = normQuestion(q, p.questions.length);
        if(!nq.question){ toast("题干不能为空","bad"); return }
        if(!nq.answer){ toast("请填写正确答案","bad"); return }
        if(warns.length && !confirm("提示：\n" + warns.join("\n") + "\n\n仍要保存吗？")) return;
        if(isNew) p.questions.push(nq); else p.questions[idx] = nq;
        p.totalScore = sum(p.questions.map(x => x.score));
        saveDB(true); close(); toast("题目已保存","ok"); go("detail", { id:p.id });
      };
    }
  });
}
function parseTextQuestions(text){
  const blocks = String(text).split(/\n\s*\n+/).map(b => b.trim()).filter(Boolean);
  const out = [];
  blocks.forEach(b => {
    const lines = b.split(/\n/).map(l => l.trim()).filter(l => l !== "");
    let question = "", answer = "", explanation = "", score = "", type = "";
    const options = [];
    lines.forEach(l => {
      if(/^(答案|正确答案|参考答案|标准答案|answer)\s*[:：]/i.test(l)) answer = l.replace(/^(答案|正确答案|参考答案|标准答案|answer)\s*[:：]\s*/i,"");
      else if(/^(解析|答案解析|分析|explanation)\s*[:：]/i.test(l)) explanation = l.replace(/^(解析|答案解析|分析|explanation)\s*[:：]\s*/i,"");
      else if(/^(分值|分数|score)\s*[:：]/i.test(l)) score = l.replace(/^(分值|分数|score)\s*[:：]\s*/i,"");
      else if(/^(题型|type)\s*[:：]/i.test(l)) type = l.replace(/^(题型|type)\s*[:：]\s*/i,"");
      else if(/^[A-Ha-h]\s*[.、．:：)）]\s*/.test(l)) options.push(l);
      else if(!question) question = l;
      else question += "\n" + l;
    });
    if(!question && !options.length) return;
    out.push({ question, options, answer, explanation, score, type });
  });
  return out;
}
function batchPasteQuestions(p){
  modal({
    title:"📋 批量粘贴题目 · " + esc(p.title), wide:true,
    body:'<div class="alert pr"><span class="ai">💡</span><div>按下面格式粘贴，<b>题目之间空一行</b>；选项行以 A. B. 开头；答案 / 解析 / 分值 / 题型行可选。</div></div>' +
      '<pre class="mono" style="background:var(--surface2);padding:.7rem;border-radius:8px;overflow:auto;font-size:.76rem;line-height:1.7">' + [
        '1. 下列时间复杂度中增长最快的是？',
        'A. O(log n)',
        'B. O(n)',
        'C. O(n log n)',
        'D. O(n²)',
        '答案：D',
        '解析：n² 增长最快',
        '分值：5',
        '',
        '栈的两种基本操作是入栈和 ___ 。',
        '答案：出栈|pop',
        '题型：填空',
        '',
        '队列是一种先进先出的线性表。',
        '答案：对',
        '题型：判断'
      ].join("<br>") + '</pre>' +
      '<div class="field"><label class="label">粘贴内容</label><textarea class="textarea" id="bp" style="min-height:13rem;font-size:.85rem" placeholder="把题目粘贴到这里…"></textarea></div>' +
      '<div id="bp-prev"></div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn" id="bp-test">🔍 预览解析</button><button class="btn p" id="bp-ok">导入到本试卷</button>',
    onMount(root, close){
      let parsed = [];
      root.querySelector("#bp-test").onclick = () => {
        const t = root.querySelector("#bp").value;
        const raw = parseTextQuestions(t);
        parsed = raw.map((r,i) => normQuestion(r,i)).map(x => x.q).filter(q => q.question);
        root.querySelector("#bp-prev").innerHTML = parsed.length
          ? '<div class="alert ok"><span class="ai">✅</span><div>解析出 <b>' + parsed.length + '</b> 道题目</div></div>' +
            '<div style="max-height:14rem;overflow:auto">' + parsed.map((q,i) =>
              '<div class="li" style="padding:.5rem 0"><div class="li-main"><div class="li-t clamp2">' + (i+1) + '. ' + rich(q.question) + '</div>' +
              '<div class="li-s">答案 ' + esc(displayAnswer(q)) + ' · ' + q.score + ' 分</div></div>' +
              '<span class="badge ' + q.type + '">' + typeName(q.type) + '</span></div>').join("") + '</div>'
          : '<div class="alert bad"><span class="ai">⚠️</span><div>没有解析出题目，请检查格式。</div></div>';
      };
      root.querySelector("#bp-ok").onclick = () => {
        const t = root.querySelector("#bp").value;
        if(!t.trim()){ toast("内容为空","warn"); return }
        const raw = parseTextQuestions(t);
        const qs = raw.map((r,i) => normQuestion(r, p.questions.length + i)).map(x => x.q).filter(q => q.question && q.answer);
        if(!qs.length){ toast("没有可导入的题目（题干与答案均不能为空）","bad",3000); return }
        qs.forEach(q => p.questions.push(q));
        p.totalScore = sum(p.questions.map(x => x.score));
        saveDB(true); close(); toast("已导入 " + qs.length + " 道题目","ok"); go("detail",{id:p.id});
      };
    }
  });
}

/* ========== 17.5 本地保险库 / iCloud 云同步 / AI 讲解 ========== */
const VAULT = { key:null, warned:false, fails:0, lockedUntil:0, hasSubtle:!!(typeof crypto !== "undefined" && crypto.subtle) };
/* 没有 Web Crypto 就直接拒绝创建/保存：Base64 只是编码不是加密，不能当安全降级方案 */
function vaultWarnOnce(){ if(!VAULT.warned){ VAULT.warned = true; toast("当前环境不支持 Web Crypto（crypto.subtle），无法加密存储，已禁用保险库。请改用 HTTPS 访问或更换现代浏览器","warn",5200); } }
function b64buf(buf){ const u = new Uint8Array(buf); let s = ""; for(let i=0;i<u.length;i++) s += String.fromCharCode(u[i]); return btoa(s); }
function unb64(str){ const bin = atob(str); const u = new Uint8Array(bin.length); for(let i=0;i<bin.length;i++) u[i] = bin.charCodeAt(i); return u; }
async function vaultDerive(pw, salt, iter){
  const km = await crypto.subtle.importKey("raw", new TextEncoder().encode(pw), "PBKDF2", false, ["deriveKey"]);
  return crypto.subtle.deriveKey({ name:"PBKDF2", salt:salt, iterations:iter, hash:"SHA-256" }, km, { name:"AES-GCM", length:256 }, false, ["encrypt","decrypt"]);
}
function vaultHas(){ return !!store.get(KEY.vault); }
function vaultMeta(){ try{ return JSON.parse(store.get(KEY.vault) || "{}"); }catch(e){ return {} } }
async function vaultCreate(pw){
  if(!VAULT.hasSubtle){ vaultWarnOnce(); return false; }
  const salt = crypto.getRandomValues(new Uint8Array(16));
  VAULT.key = await vaultDerive(pw, salt, 120000);
  store.set(KEY.vault, JSON.stringify({ v:1, iter:120000, salt:b64buf(salt), ct:null, iv:null }));
  await vaultPersist({});
  VAULT.fails = 0; VAULT.lockedUntil = 0;
  return true;
}
async function vaultUnlock(pw){
  if(!VAULT.hasSubtle){ vaultWarnOnce(); return false; }
  if(Date.now() < VAULT.lockedUntil){
    toast("错误次数过多，请 " + Math.ceil((VAULT.lockedUntil - Date.now())/1000) + " 秒后再试","warn");
    return false;
  }
  const meta = vaultMeta(); if(!meta.salt) return false;
  /* 旧版无 Web Crypto 时留下的是 Base64 明文库（有 ct 没 iv）：直接清除，要求重建 */
  if(meta.ct && !meta.iv){
    toast("检测到旧版未加密的保险库，已清除；请重新创建并重新保存密钥","warn",5200);
    store.del(KEY.vault); VAULT.key = null;
    return false;
  }
  let key; try{ key = await vaultDerive(pw, unb64(meta.salt), meta.iter || 120000); }catch(e){ return false }
  if(meta.ct){
    try{ await crypto.subtle.decrypt({ name:"AES-GCM", iv:unb64(meta.iv) }, key, unb64(meta.ct)); }
    catch(e){
      VAULT.fails++;
      if(VAULT.fails >= 5){ VAULT.lockedUntil = Date.now() + 30000; VAULT.fails = 0; toast("连续输错 5 次，保险库锁定 30 秒","warn",4200); }
      return false;
    }
  }
  VAULT.fails = 0; VAULT.key = key; return true;
}
function vaultLock(){ VAULT.key = null; }
async function vaultPersist(secrets){
  if(!VAULT.hasSubtle){ vaultWarnOnce(); throw new Error("当前环境不支持 Web Crypto，无法加密保存"); }
  const meta = vaultMeta();
  if(!VAULT.key) throw new Error("保险库未解锁");
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name:"AES-GCM", iv:iv }, VAULT.key, new TextEncoder().encode(JSON.stringify(secrets)));
  meta.iv = b64buf(iv); meta.ct = b64buf(ct);
  store.set(KEY.vault, JSON.stringify(meta));
}
async function vaultSecrets(){
  if(!VAULT.key) return null;
  const meta = vaultMeta();
  if(!meta.ct) return {};
  const pt = await crypto.subtle.decrypt({ name:"AES-GCM", iv:unb64(meta.iv) }, VAULT.key, unb64(meta.ct));
  return JSON.parse(new TextDecoder().decode(pt) || "{}");
}
async function vaultPutSecret(name, val){ const s = (await vaultSecrets()) || {}; s[name] = val; await vaultPersist(s); }
async function vaultGetSecret(name){
  if(!vaultHas()) return null;
  if(!VAULT.key && !await ensureUnlocked()) return null;
  const s = await vaultSecrets(); return s ? (s[name] || null) : null;
}
async function vaultRekey(pw, secrets){
  if(!VAULT.hasSubtle){ vaultWarnOnce(); return false; }
  const salt = crypto.getRandomValues(new Uint8Array(16));
  VAULT.key = await vaultDerive(pw, salt, 120000);
  store.set(KEY.vault, JSON.stringify({ v:1, iter:120000, salt:b64buf(salt), ct:null, iv:null }));
  await vaultPersist(secrets);
  return true;
}
async function ensureUnlocked(){
  if(VAULT.key) return true;
  if(!VAULT.hasSubtle){ vaultWarnOnce(); return false; }
  if(Date.now() < VAULT.lockedUntil){
    toast("错误次数过多，请 " + Math.ceil((VAULT.lockedUntil - Date.now())/1000) + " 秒后再试","warn");
    return false;
  }
  if(!vaultHas()){
    const pw = await promptBox({ title:"创建本地保险库", label:"设置主密码（至少 8 位）", hint:"用于 AES-GCM 加密 API Key 等本机敏感项，仅存本机；遗忘无法找回", password:true });
    if(pw == null || pw === "") return false;
    if(String(pw).length < 8){ toast("主密码至少 8 位","warn"); return false; }
    const pw2 = await promptBox({ title:"创建本地保险库", label:"再次输入主密码确认", password:true });
    if(pw2 !== pw){ toast("两次输入不一致","bad"); return false; }
    return await vaultCreate(pw);
  }
  const pw = await promptBox({ title:"解锁保险库", label:"输入主密码以解锁本机加密的密钥", password:true });
  if(pw == null) return false;
  if(await vaultUnlock(pw)) return true;
  if(Date.now() >= VAULT.lockedUntil) toast("主密码错误","bad");
  return false;
}
/* ---------- iCloud 云盘读写层 ----------
   三种运行形态，对外统一接口：
   app  打包成 iOS 应用：WKWebView 注入 window.__icloud.postMessage，Swift 侧读写 iCloud Drive 容器
   dir  桌面浏览器文件系统访问 API：用户授权一个 iCloud 云盘文件夹，句柄存 IndexedDB 复用
   file 移动端浏览器兜底：只能整包导入导出
   云盘目录结构与此前完全一致：根/meta.json、根/papers/index.json、根/papers/<id>.json、
   根/wrong/wrong-book.json、根/wrong/by-type/<题型>.json */
/* ---------- WebDAV 读写层（与 iCloud 并列的第二后端） ----------
   同一份远端目录结构：根/meta.json、根/papers/index.json、根/papers/<id>.json、
   根/wrong/wrong-book.json、根/wrong/by-type/<题型>.json；
   方法：MKCOL 建目录 / PUT 写 / GET 读 / PROPFIND 列目录，Basic 鉴权，密码存本机保险库。 */
function syncProvider(){
  const p = String(cfg("sync.provider") || "");
  if(p === "webdav" || p === "server" || p === "icloud") return p;
  return davIsWebPage() ? "server" : "icloud";
}
function cloudLabel(){ const p = syncProvider(); return p === "webdav" ? "WebDAV" : (p === "server" ? "网站后端" : "iCloud"); }
function davRootName(){
  const r = String(cfg("sync.davRoot") || "zhiyue-tiku").trim().replace(/^\/+|\/+$/g, "");
  return r || "zhiyue-tiku";
}
function davBase(){
  let b = String(cfg("sync.davBase") || "").trim();
  if(!b) return "";
  if(!/^https?:\/\//i.test(b)) b = "https://" + b;
  return b.replace(/\/+$/, "");
}
function davEncodePath(rel){
  const segs = String(rel || "").split("/").map(s => s.trim()).filter(Boolean);
  return "/" + [davRootName()].concat(segs).map(encodeURIComponent).join("/");
}
function davFullUrl(rel){
  const base = davBase();
  if(!base) throw new Error("还没填 WebDAV 地址（设置 → 云同步 → WebDAV 地址）");
  return base + davEncodePath(rel);
}
/* 部署版后端提供 /api/webdav 同源转发，自动绕开浏览器跨域（CORS）限制 */
let DAV_BACKEND_READY = null;
function davIsWebPage(){ return location.protocol === "http:" || location.protocol === "https:"; }
function davBackendReady(){
  if(DAV_BACKEND_READY !== null) return Promise.resolve(DAV_BACKEND_READY);
  if(!davIsWebPage()){ DAV_BACKEND_READY = false; return Promise.resolve(false); }
  return fetch("/api/health", { cache:"no-store", credentials:"same-origin" }).then(res => res.ok ? res.json() : null).then(json => {
    DAV_BACKEND_READY = !!(json && (json.webdavProxy || json.store));
    return DAV_BACKEND_READY;
  }).catch(() => { DAV_BACKEND_READY = false; return false; });
}
function davApplyProxy(px, full){
  return px.indexOf("{url}") >= 0 ? px.replace(/\{url\}/g, encodeURIComponent(full)) : px + encodeURIComponent(full);
}
async function davFailDetail(res){
  try{
    const ct = String(res.headers.get("content-type") || "");
    if(ct.indexOf("application/json") >= 0){ const j = await res.json(); if(j && j.error) return "（" + j.error + "）"; }
  }catch(e){}
  return "";
}
async function davPassword(){
  let p = await vaultGetSecret("davPass");
  if(!p && await ensureUnlocked()) p = await vaultGetSecret("davPass");
  if(!p) throw new Error("还没保存 WebDAV 密码：在云同步卡片里粘贴后点「保存密码」");
  return p;
}
async function davAuth(){
  const u = String(cfg("sync.davUser") || "").trim();
  if(!u) throw new Error("还没填 WebDAV 账号（设置 → 云同步）");
  const p = await davPassword();
  return "Basic " + btoa(unescape(encodeURIComponent(u + ":" + p)));
}
async function davReq(method, rel, body, headers){
  const full = davFullUrl(rel);
  const auth = await davAuth();
  const extra = headers || {};
  if(await davBackendReady()){
    /* 统一走标准 POST + JSON 信封，避免站点网关拦截 MKCOL / PROPFIND 等非标准 HTTP 方法 */
    let bodyText = null;
    if(body != null){
      try{ bodyText = (typeof body === "string") ? body : (typeof body.text === "function" ? await body.text() : String(body)); }
      catch(e){ bodyText = String(body); }
    }
    const davHeaders = Object.assign({ "Authorization": auth }, extra);
    let resp;
    try{
      resp = await fetch("/api/webdav", {
        method:"POST",
        headers:{ "Content-Type":"application/json;charset=utf-8" },
        body:JSON.stringify({ url:full, method:method, headers:davHeaders, body:bodyText }),
        mode:"cors", credentials:"same-origin", cache:"no-store"
      });
    }catch(e){
      throw new Error("网络请求被拦截或地址不可达（" + (e && e.message ? e.message : e) + "）；请刷新页面后重试，或检查本站后端转发是否可用");
    }
    let json = null;
    try{ json = await resp.json(); }catch(e){}
    if(!resp.ok || !json || json.ok !== true){
      const msg = (json && json.error) ? json.error : ("HTTP " + resp.status);
      throw new Error("网站后端转发失败：" + msg);
    }
    const st = Number(json.status) || 502;
    const status = (st >= 200 && st <= 599) ? st : 502;
    const text = json.body == null ? "" : String(json.body);
    const noBody = (status === 204 || status === 205 || status === 304);
    return new Response(noBody ? null : text, { status:status, headers:(json.headers && typeof json.headers === "object") ? json.headers : {} });
  }
  let url = full;
  const px = String(cfg("sync.davProxy") || "").trim();
  if(px) url = davApplyProxy(px, full);
  const reqHeaders = Object.assign({ "Authorization": auth }, extra);
  try{
    return await fetch(url, { method:method, headers:reqHeaders, body:body, mode:"cors", credentials:"omit", redirect:"follow" });
  }catch(e){
    const hint = davIsWebPage() ? "；请刷新页面后重试，或检查本站后端转发是否可用" : "；双击打开本页时请填「CORS 中转地址」，或改用本地 http 服务打开";
    throw new Error("网络请求被拦截或地址不可达（" + (e && e.message ? e.message : e) + "）" + hint);
  }
}
async function davMkdir(rel){
  const res = await davReq("MKCOL", rel, null, {});
  if(res.ok || res.status === 201 || res.status === 405 || res.status === 301) return true;
  if(res.status === 401 || res.status === 403) throw new Error("WebDAV 鉴权失败（" + res.status + "）：账号或应用密码不对");
  if(res.status === 409) throw new Error("上级目录不存在：" + rel);
  if(res.status === 404) throw new Error("创建目录失败 404：请先在网盘里新建「" + davRootName() + "」文件夹（坚果云需在「我的文件」里新建），或在设置里把远端目录改成已存在的文件夹名");
  throw new Error("创建目录失败 " + res.status + (await davFailDetail(res)) + "：" + rel);
}
async function davMkdirPath(rel){
  const segs = String(rel || "").split("/").filter(Boolean);
  let cur = "";
  await davMkdir(cur);
  for(const s of segs){ cur = cur ? cur + "/" + s : s; await davMkdir(cur); }
  return true;
}
async function davPut(rel, text){
  let res = await davReq("PUT", rel, new Blob([String(text)], { type:"application/json;charset=utf-8" }), { "Content-Type":"application/json;charset=utf-8" });
  if(res.status === 409){
    const parent = String(rel || "").split("/").slice(0, -1).join("/");
    try{ await davMkdirPath(parent); }catch(e){}
    res = await davReq("PUT", rel, new Blob([String(text)], { type:"application/json;charset=utf-8" }), { "Content-Type":"application/json;charset=utf-8" });
  }
  if(res.ok || res.status === 201 || res.status === 204) return true;
  if(res.status === 401 || res.status === 403) throw new Error("WebDAV 鉴权失败（" + res.status + "）");
  if(res.status === 409) throw new Error("远端目录不存在：" + rel + "（先在服务器上建好根目录 " + davRootName() + "）");
  throw new Error("写入失败 " + res.status + (await davFailDetail(res)) + "：" + rel);
}
async function davGet(rel){
  const res = await davReq("GET", rel, null, {});
  if(res.status === 404) return null;
  if(res.status === 401 || res.status === 403) throw new Error("WebDAV 鉴权失败（" + res.status + "）");
  if(!res.ok) throw new Error("读取失败 " + res.status + (await davFailDetail(res)) + "：" + rel);
  return await res.text();
}
async function davList(rel){
  const body = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>';
  const res = await davReq("PROPFIND", rel, body, { "Depth":"1", "Content-Type":"application/xml;charset=utf-8" });
  if(res.status === 404) return [];
  if(res.status === 401 || res.status === 403) throw new Error("WebDAV 鉴权失败（" + res.status + "）");
  if(!res.ok && res.status !== 207) throw new Error("列目录失败 " + res.status + (await davFailDetail(res)) + "：" + rel);
  const xml = await res.text();
  const out = [];
  const blocks = xml.match(/<(?:d:)?response[\s>][\s\S]*?<\/(?:d:)?response>/gi) || [];
  blocks.forEach(b => {
    const href = (b.match(/<(?:d:)?href>([\s\S]*?)<\/(?:d:)?href>/i) || [])[1] || "";
    const isDir = /<(?:d:)?collection\s*\/?>/i.test(b);
    let name = "";
    try{ name = decodeURIComponent(href.trim().replace(/\/$/, "").split("/").pop() || ""); }catch(e){ name = href.trim().split("/").pop() || ""; }
    if(!name || name === davRootName()) return;
    out.push({ name:name, kind:isDir ? "directory" : "file" });
  });
  return out;
}
/* ---------- 网站后端存储读写层（/api/store，部署版默认的云同步后端） ---------- */
function storeQuery(rel){
  return String(rel || "").split("/").map(s => s.trim()).filter(Boolean).map(encodeURIComponent).join("/");
}
async function storeReq(method, op, rel, body, headers){
  const q = storeQuery(rel);
  const url = "/api/store/" + op + (q ? ("?path=" + q) : "");
  try{
    return await fetch(url, { method:method, headers:headers || {}, body:body, mode:"cors", credentials:"same-origin", cache:"no-store" });
  }catch(e){
    throw new Error("网站后端存储不可用（" + (e && e.message ? e.message : e) + "），请刷新页面重试");
  }
}
async function storeFailDetail(res){
  try{ const ct = String(res.headers.get("content-type") || ""); if(ct.indexOf("application/json") >= 0){ const j = await res.json(); if(j && j.error) return "（" + j.error + "）"; } }catch(e){}
  return "";
}
async function storeMkdir(rel){
  const res = await storeReq("POST", "mkdir", rel);
  if(res.ok) return true;
  throw new Error("创建后端目录失败 " + res.status + (await storeFailDetail(res)) + "：" + rel);
}
async function storeRead(rel){
  const res = await storeReq("GET", "read", rel);
  if(res.status === 404) return null;
  if(!res.ok) throw new Error("读取后端数据失败 " + res.status + (await storeFailDetail(res)) + "：" + rel);
  return await res.text();
}
async function storeWrite(rel, text){
  const res = await storeReq("POST", "write", rel, new Blob([String(text)], { type:"application/json;charset=utf-8" }), { "Content-Type":"application/json;charset=utf-8" });
  if(res.ok) return true;
  throw new Error("保存到网站后端失败 " + res.status + (await storeFailDetail(res)) + "：" + rel);
}
async function storeList(rel){
  const res = await storeReq("GET", "list", rel);
  if(res.status === 404) return [];
  if(!res.ok) throw new Error("列出后端目录失败 " + res.status + (await storeFailDetail(res)) + "：" + rel);
  const j = await res.json();
  return Array.isArray(j.items) ? j.items : [];
}
const CLOUD_MODE_NAME = { app:"应用内 iCloud（iOS 应用）", dir:"iCloud 云盘文件夹（桌面浏览器）", file:"文件导入导出（浏览器兜底）", dav:"WebDAV 服务器", server:"网站后端（本站存储）" };
function cloudRootName(){
  const r = String(cfg("sync.root") || "智阅题库").trim().replace(/^\/+|\/+$/g, "");
  return r || "智阅题库";
}
function cloudBridge(){ return (window.__icloud && typeof window.__icloud.postMessage === "function") ? window.__icloud : null; }
function cloudMode(){
  if(syncProvider() === "webdav") return "dav";
  if(syncProvider() === "server") return "server";
  const m = String(cfg("sync.mode") || "auto");
  if(m === "app" || m === "dir" || m === "file") return m;
  if(cloudBridge()) return "app";
  if(window.showDirectoryPicker) return "dir";
  return "file";
}
/* ---- IndexedDB：持久保存用户授权的目录句柄 ---- */
function cloudIDB(){
  return new Promise((res, rej) => {
    const rq = indexedDB.open("zhiyue-cloud", 1);
    rq.onupgradeneeded = () => { const db = rq.result; if(!db.objectStoreNames.contains("handles")) db.createObjectStore("handles"); };
    rq.onsuccess = () => res(rq.result);
    rq.onerror = () => rej(rq.error || new Error("无法打开本地句柄库"));
  });
}
async function cloudHandleGet(key){
  const db = await cloudIDB();
  return await new Promise((res, rej) => {
    const tx = db.transaction("handles", "readonly");
    const rq = tx.objectStore("handles").get(key);
    rq.onsuccess = () => res(rq.result || null);
    rq.onerror = () => rej(rq.error);
  });
}
async function cloudHandlePut(key, val){
  const db = await cloudIDB();
  return await new Promise((res, rej) => {
    const tx = db.transaction("handles", "readwrite");
    tx.objectStore("handles").put(val, key);
    tx.oncomplete = () => res(true);
    tx.onerror = () => rej(tx.error);
  });
}
let CLOUD_DIR = null;
async function cloudPickDir(){
  if(!window.showDirectoryPicker) throw new Error("当前浏览器不支持选择文件夹：电脑请用 Chrome / Edge，手机请用 iOS 应用版");
  const h = await window.showDirectoryPicker({ id:"zhiyue-tiku", mode:"readwrite" });
  await cloudHandlePut("root", h);
  CLOUD_DIR = h;
  toast("已绑定文件夹：" + (h.name || "") + "（下次自动使用）", "ok", 3600);
  return h;
}
async function cloudDir(create){
  if(CLOUD_DIR) return CLOUD_DIR;
  let h = await cloudHandleGet("root");
  if(h && h.queryPermission){
    let p = await h.queryPermission({ mode:"readwrite" });
    if(p !== "granted"){ try{ p = await h.requestPermission({ mode:"readwrite" }) }catch(e){ p = "denied" } }
    if(p !== "granted") h = null;
  }
  if(!h && create) h = await cloudPickDir();
  if(!h) throw new Error("还没有绑定 iCloud 文件夹，请点「📁 选择 iCloud 文件夹」");
  CLOUD_DIR = h;
  return h;
}
const cloudSplit = p => String(p || "").split("/").map(s => s.trim()).filter(Boolean);
async function cloudResolve(root, path, create){
  const parts = cloudSplit(path);
  const file = parts.pop();
  let dir = root;
  for(const seg of parts) dir = await dir.getDirectoryHandle(seg, { create: !!create });
  return { dir:dir, file:file };
}
/* ---- iOS 桥：postMessage 出去，Swift 侧回调 window.__icloudResolve ---- */
let CLOUD_SEQ = 0;
const CLOUD_WAIT = new Map();
window.__icloudResolve = function(id, ok, data){
  const w = CLOUD_WAIT.get(id); if(!w) return;
  CLOUD_WAIT.delete(id);
  if(ok) w.res(data); else w.rej(new Error(String(data || "iCloud 读写失败")));
};
function cloudBridgeCall(op, payload){
  return new Promise((res, rej) => {
    const b = cloudBridge();
    if(!b){ rej(new Error("当前页面没有 iCloud 桥接，请用打包好的 iOS 应用打开")); return; }
    const id = "c" + (++CLOUD_SEQ);
    CLOUD_WAIT.set(id, { res:res, rej:rej });
    try{ b.postMessage(Object.assign({ id:id, op:op, root:cloudRootName() }, payload || {})); }
    catch(e){ CLOUD_WAIT.delete(id); rej(e); return; }
    setTimeout(() => { if(CLOUD_WAIT.has(id)){ CLOUD_WAIT.delete(id); rej(new Error("iCloud 桥接超时（" + op + "）")); } }, 25000);
  });
}
const Cloud = {
  mode(){ return cloudMode(); },
  async mkdir(path){
    const m = cloudMode();
    if(m === "app"){ await cloudBridgeCall("mkdir", { path:path }); return true; }
    if(m === "dav"){ await davMkdirPath(path); return true; }
    if(m === "server"){ await storeMkdir(path); return true; }
    if(m === "dir"){ const root = await cloudDir(true); if(path) await cloudResolve(root, path, true); return true; }
    return false;
  },
  async read(path){
    const m = cloudMode();
    if(m === "app"){ const r = await cloudBridgeCall("read", { path:path }); return (r && typeof r.text === "string") ? r.text : (typeof r === "string" ? r : null); }
    if(m === "dav"){ return await davGet(path); }
    if(m === "server"){ return await storeRead(path); }
    if(m === "dir"){
      const root = await cloudDir(false);
      const r = await cloudResolve(root, path, false);
      try{ const fh = await r.dir.getFileHandle(r.file); return await (await fh.getFile()).text(); }
      catch(e){ return null; }
    }
    return null;
  },
  async write(path, text){
    const m = cloudMode();
    if(m === "app"){ await cloudBridgeCall("write", { path:path, text:String(text) }); return true; }
    if(m === "dav"){ await davPut(path, String(text)); return true; }
    if(m === "server"){ await storeWrite(path, String(text)); return true; }
    if(m === "dir"){
      const root = await cloudDir(true);
      const r = await cloudResolve(root, path, true);
      const fh = await r.dir.getFileHandle(r.file, { create:true });
      const w = await fh.createWritable();
      await w.write(new Blob([String(text)], { type:"application/json;charset=utf-8" }));
      await w.close();
      return true;
    }
    throw new Error("当前浏览器不能直接写文件，请用「导出全量备份」或安装 iOS 应用版");
  },
  async list(path){
    const m = cloudMode();
    if(m === "app"){ const r = await cloudBridgeCall("list", { path:path }); return Array.isArray(r) ? r : ((r && r.items) || []); }
    if(m === "dav"){ return await davList(path); }
    if(m === "server"){ return await storeList(path); }
    if(m === "dir"){
      const root = await cloudDir(false);
      let dir = root;
      for(const seg of cloudSplit(path)) dir = await dir.getDirectoryHandle(seg);
      const out = [];
      for await (const ent of dir.entries()) out.push({ name:ent[0], kind:ent[1].kind });
      return out;
    }
    return [];
  },
  async ensure(){
    const m = cloudMode();
    if(m === "file") throw new Error("当前浏览器只能导入导出，无法直接写 iCloud");
    await this.mkdir("papers"); await this.mkdir("wrong"); await this.mkdir("wrong/by-type"); await this.mkdir("study");
    await this.mkdir("assets"); await this.mkdir("assets/files");
    return true;
  }
};
function cloudReport(text){
  modal({
    title:"云同步自检报告",
    body:'<textarea class="textarea" id="diag-txt" readonly style="width:100%;min-height:220px;font-size:.82rem;line-height:1.7;white-space:pre-wrap">' + esc(text) + '</textarea>' +
      '<div class="hint" style="margin-top:.5rem">复制这段文字（或截图）发给我，就能直接定位卡在哪一步。</div>',
    footer:'<button class="btn g" data-cls>关闭</button><button class="btn p" data-cpy>复制报告</button>',
    closeOnBg:true,
    onMount(root, close){
      const ta = root.querySelector("#diag-txt");
      setTimeout(() => { try{ ta.focus(); ta.select(); }catch(e){} }, 60);
      root.querySelector("[data-cls]").onclick = () => close();
      root.querySelector("[data-cpy]").onclick = async () => {
        let done = false;
        try{ await navigator.clipboard.writeText(text); done = true; }catch(e){}
        if(!done){ try{ ta.select(); done = document.execCommand("copy"); }catch(e){} }
        toast(done ? "已复制，粘贴发我即可" : "复制失败，请手动选中文字复制", done ? "ok" : "warn", 4000);
      };
    }
  });
}
/* 云盘目录清单：结构固定，上传/下载都用这一份 */
function cloudTree(){
  const puts = [];
  puts.push(["meta.json", JSON.stringify({ app:"zhiyue-tiku", version:2, updatedAt:new Date().toISOString(), papers:DB.papers.length, wrong:DB.wrong.length }, null, 2)]);
  const idx = [];
  DB.papers.forEach(p => { idx.push({ id:p.id, title:p.title, questions:(p.questions || []).length }); puts.push(["papers/" + p.id + ".json", JSON.stringify(p, null, 2)]); });
  puts.push(["papers/index.json", JSON.stringify(idx, null, 2)]);
  puts.push(["wrong/wrong-book.json", JSON.stringify({ updatedAt:new Date().toISOString(), items:DB.wrong }, null, 2)]);
  const byType = {};
  DB.wrong.forEach(w => { const t = (w.question && w.question.type) || "single"; (byType[t] = byType[t] || []).push(w); });
  Object.keys(byType).forEach(t => puts.push(["wrong/by-type/" + t + ".json", JSON.stringify({ type:t, items:byType[t] }, null, 2)]));
  // 学习数据独立放 study/：旧客户端不会重写这些文件，避免收藏 / 笔记 / 复习被覆盖。
  const st = DB.study || defaultStudy();
  puts.push(["study/user-question-states.json", JSON.stringify(Object.values(st.userQuestionStates || {}).sort((a,b) => String(a.id).localeCompare(String(b.id))), null, 2)]);
  puts.push(["study/collections.json", JSON.stringify(st.collections || [], null, 2)]);
  puts.push(["study/collection-items.json", JSON.stringify(Object.values(st.collectionItems || {}).sort((a,b) => String(a.id).localeCompare(String(b.id))), null, 2)]);
  puts.push(["study/review-states.json", JSON.stringify(Object.values(st.reviewStates || {}).sort((a,b) => String(a.questionRef).localeCompare(String(b.questionRef))), null, 2)]);
  puts.push(["study/review-events.json", JSON.stringify(st.reviewEvents || [], null, 2)]);
  puts.push(["study/daily-plan.json", JSON.stringify(st.dailyPlan || defaultDailyPlan(), null, 2)]);
  puts.push(["study/daily-records.json", JSON.stringify(Object.values(st.dailyRecords || {}).sort((a,b) => String(a.date).localeCompare(String(b.date))), null, 2)]);
  // 1.6.0 学习扩展数据
  puts.push(["study/question-merges.json", JSON.stringify(Object.values(DB.questionMerges || {}).sort((a,b) => String(a.oldQuestionRef).localeCompare(String(b.oldQuestionRef))), null, 2)]);
  puts.push(["study/knowledge-points.json", JSON.stringify((DB.knowledge && DB.knowledge.points) || [], null, 2)]);
  puts.push(["study/question-knowledge.json", JSON.stringify(Object.values((DB.knowledge && DB.knowledge.links) || {}).sort((a,b) => String(a.questionRef).localeCompare(String(b.questionRef))), null, 2)]);
  puts.push(["study/ai-analyses.json", JSON.stringify(DB.aiAnalyses || [], null, 2)]);
  puts.push(["study/exam-plans.json", JSON.stringify(DB.examPlans || {}, null, 2)]);
  puts.push(["study/notifications.json", JSON.stringify(DB.notifications || {}, null, 2)]);
  puts.push(["assets/index.json", JSON.stringify(DB.assets || {}, null, 2)]);
  (DB.assets && DB.assets.items || []).forEach(m => {
    const d = (typeof ASSET_MEM !== "undefined") ? ASSET_MEM[m.assetId] : "";
    if(d) puts.push(["assets/files/" + m.assetId + ".json", JSON.stringify({ assetId:m.assetId, mimeType:m.mimeType, dataUrl:d })]);
  });
  return puts;
}
async function syncUpload(manual){
  if(!cfg("sync.enabled") && !manual) return false;
  const m = cloudMode();
  if(m === "file"){ if(manual){ cloudExportBundle(); return true; } return false; }
  try{
    await Cloud.ensure();
    const puts = cloudTree();
    for(const pr of puts) await Cloud.write(pr[0], pr[1]);
    DB.settings.sync.lastUpload = new Date().toISOString();
    saveDB();
    if(manual) toast("已写入 " + cloudLabel() + "：" + DB.papers.length + " 套试卷 / " + DB.wrong.length + " 条错题（含解析）", "ok");
    return true;
  }catch(e){ if(manual) toast(cloudLabel() + " 上传失败：" + e.message, "bad", 5200); return false; }
}
async function syncDownload(manual){
  if(cloudMode() === "file"){ if(manual) toast("当前浏览器不支持直接读取 iCloud，请用「恢复备份」导入文件", "warn", 4200); return null; }
  try{
    let addedP = 0, addedW = 0;
    const rawIdx = await Cloud.read("papers/index.json");
    if(rawIdx){
      let idx = [];
      try{ idx = JSON.parse(rawIdx) }catch(e){ idx = [] }
      for(const it of (idx || [])){
        if(!it || !it.id) continue;
        if(DB.papers.some(p => p.id === it.id)) continue;
        const rawPaper = await Cloud.read("papers/" + it.id + ".json");
        if(!rawPaper) continue;
        try{ DB.papers.push(JSON.parse(rawPaper)); addedP++; }catch(e){}
      }
    }
    const rawWrong = await Cloud.read("wrong/wrong-book.json");
    if(rawWrong){
      let book = null; try{ book = JSON.parse(rawWrong) }catch(e){}
      const items = (book && book.items) || [];
      items.forEach(w => {
        const key = w.key || w.id;
        const loc = DB.wrong.find(x => (x.key || x.id) === key);
        if(!loc){ DB.wrong.push(w); addedW++; }
        else { if(w.mastered && !loc.mastered) loc.mastered = true; if((w.wrongCount || 0) > (loc.wrongCount || 0)) loc.wrongCount = w.wrongCount; }
      });
    }
    let studyChanged = false;
    const st = DB.study || (DB.study = defaultStudy());
    const readJSONCloud = async (path) => { try{ const raw = await Cloud.read(path); return raw ? JSON.parse(raw) : null }catch(e){ return null } };
    const rUQ = await readJSONCloud("study/user-question-states.json");
    if(Array.isArray(rUQ)){
      rUQ.forEach(r => {
        if(!r || !r.id) return;
        const m = studyMergeState(st.userQuestionStates[r.id], r);
        if(JSON.stringify(m) !== JSON.stringify(st.userQuestionStates[r.id])){ st.userQuestionStates[r.id] = m; studyChanged = true }
      });
    }
    const rCols = await readJSONCloud("study/collections.json");
    if(Array.isArray(rCols)){ const r = studyMergeCollections(st.collections, rCols); if(r.changed){ st.collections = r.list; studyChanged = true } }
    const rItems = await readJSONCloud("study/collection-items.json");
    if(Array.isArray(rItems)){ const r = studyMergeItems(st.collectionItems, rItems); if(r.changed){ st.collectionItems = r.items; studyChanged = true } }
    const rRS = await readJSONCloud("study/review-states.json");
    const rRE = await readJSONCloud("study/review-events.json");
    if(Array.isArray(rRS) || Array.isArray(rRE)){
      const r = studyMergeReview(st.reviewStates, st.reviewEvents, Array.isArray(rRS) ? rRS : [], Array.isArray(rRE) ? rRE : []);
      if(r.changed){ st.reviewStates = r.states; st.reviewEvents = r.events; studyChanged = true }
    }
    const rPlan = await readJSONCloud("study/daily-plan.json");
    if(rPlan && typeof rPlan === "object"){
      const mergedPlan = studyMergePlan(st.dailyPlan || defaultDailyPlan(), rPlan);
      if((mergedPlan.updatedAt || "") !== ((st.dailyPlan || {}).updatedAt || "")){ st.dailyPlan = mergedPlan; studyChanged = true }
    }
    const rDaily = await readJSONCloud("study/daily-records.json");
    if(Array.isArray(rDaily)){
      rDaily.forEach(r => {
        if(!r || !r.date) return;
        const m = studyMergeDaily(st.dailyRecords[r.date], r);
        if(JSON.stringify(m) !== JSON.stringify(st.dailyRecords[r.date])){ st.dailyRecords[r.date] = m; studyChanged = true }
      });
    }
    // 1.6.0 扩展数据合并
    let v16Changed = false;
    const rMerges = await readJSONCloud("study/question-merges.json");
    if(Array.isArray(rMerges)){ const r = v16MergeMergesWeb(DB.questionMerges || {}, rMerges); if(r.changed){ DB.questionMerges = r.map; v16Changed = true } }
    if(!DB.knowledge) DB.knowledge = { knowledgeSchemaVersion:1, points:[], links:{} };
    const rKps = await readJSONCloud("study/knowledge-points.json");
    if(Array.isArray(rKps)){ const r = v16MergeKnowledgeWeb(DB.knowledge, { points:rKps, links:{} }); if(r.changed){ DB.knowledge = r.data; v16Changed = true } }
    const rKLinks = await readJSONCloud("study/question-knowledge.json");
    if(Array.isArray(rKLinks)){
      const links = {}; rKLinks.forEach(l => { if(l && l.questionRef) links[l.questionRef] = l });
      const r = v16MergeKnowledgeWeb(DB.knowledge, { points:[], links:links });
      if(r.changed){ DB.knowledge = r.data; v16Changed = true }
    }
    const rAnalyses = await readJSONCloud("study/ai-analyses.json");
    if(Array.isArray(rAnalyses)){ const r = v16MergeAnalysesWeb(DB.aiAnalyses || [], rAnalyses); if(r.changed){ DB.aiAnalyses = r.items; v16Changed = true } }
    const rExam = await readJSONCloud("study/exam-plans.json");
    if(rExam && typeof rExam === "object"){ const r = v16MergeExamPlansWeb(DB.examPlans || {}, rExam); if(r.changed){ DB.examPlans = r.data; v16Changed = true } }
    const rNotify = await readJSONCloud("study/notifications.json");
    if(rNotify && typeof rNotify === "object" && ((Date.parse(rNotify.updatedAt)||0) > (Date.parse((DB.notifications||{}).updatedAt)||0))){ DB.notifications = rNotify; v16Changed = true }
    if(!DB.assets) DB.assets = { assetSchemaVersion:1, items:[] };
    const rAssetIdx = await readJSONCloud("assets/index.json");
    if(rAssetIdx && typeof rAssetIdx === "object"){
      const r = v16MergeAssetsWeb(DB.assets, rAssetIdx);
      if(r.changed){ DB.assets = r.index; v16Changed = true }
      for(const meta of (DB.assets.items || [])){
        if(!meta || !meta.assetId || ASSET_MEM[meta.assetId]) continue;
        const f = await readJSONCloud("assets/files/" + meta.assetId + ".json");
        if(f && f.dataUrl){ ASSET_MEM[meta.assetId] = f.dataUrl; try{ await idbPut("assets", { assetId:meta.assetId, dataUrl:f.dataUrl }) }catch(e){}; v16Changed = true }
      }
    }
    if(addedP || addedW || studyChanged || v16Changed) saveDB(true);
    if(v16Changed) try{ refreshActivePlanStatusesWeb() }catch(e){}
    if(manual) toast(cloudLabel() + " 合并完成：新增 " + addedP + " 套试卷 / " + addedW + " 条错题" + (studyChanged ? " / 学习数据已合并" : "") + (v16Changed ? " / 扩展数据已合并" : ""), "ok");
    return { addedP:addedP, addedW:addedW, studyChanged:studyChanged, v16Changed:v16Changed };
  }catch(e){ if(manual) toast(cloudLabel() + " 下载失败：" + e.message, "bad", 5200); return null; }
}
async function syncTest(){
  const m = cloudMode();
  const steps = [];
  steps.push("⓪ 运行形态：" + (CLOUD_MODE_NAME[m] || m));
  steps.push("　　目标：" + (m === "dav" ? ("WebDAV " + (davBase() || "(未填地址)") + " / " + davRootName() + "/") : (m === "server" ? "网站后端存储（本站 /api/store）" : ("iCloud 云盘 / " + cloudRootName()))));
  if(m === "file"){
    steps.push("① 当前浏览器没有目录写入能力（多为 iOS/Android 移动浏览器）。");
    steps.push("② 替代做法：安装本页打包的 iOS 应用（应用内直接读写 iCloud），或在电脑 Chrome / Edge 里点「📁 选择 iCloud 文件夹」。");
    steps.push("③ 临时同步：用「⬇ 导出全部文件」与「⬆ 从文件导入」在「文件」App 里手动传递。");
    cloudReport(steps.join("\n"));
    return false;
  }
  try{
    if(m === "dir"){ const h = await cloudDir(true); steps.push("① 文件夹写入授权已获得：" + (h.name || "(未命名)")); }
    else { await Cloud.mkdir(""); steps.push(m === "dav" ? ("① WebDAV 根目录可访问 / 已创建：" + davRootName() + "/") : (m === "server" ? "① 网站后端存储可访问" : "① iCloud 容器可访问")); }
  }catch(e){
    steps.push("① " + (m === "dav" ? "WebDAV 不可用：" : (m === "server" ? "网站后端存储不可用：" : "文件夹不可用：")) + e.message);
    cloudReport(steps.join("\n"));
    return false;
  }
  const probe = ".sync-probe.json";
  try{
    const payload = JSON.stringify({ t:new Date().toISOString(), from:"zhiyue-tiku" });
    await Cloud.write(probe, payload);
    const back = await Cloud.read(probe);
    steps.push(back === payload ? "② 写入并读回一致（读写权限正常）" : "② 写入成功，但读回内容不一致（云盘同步占用中，稍后重试）");
    steps.push("③ 结论：可以正常上传与合并下载。");
    cloudReport(steps.join("\n"));
    return true;
  }catch(e){
    steps.push("② 写入失败：" + e.message);
    steps.push("③ 结论：" + (m === "server" ? "读写未打通，请确认网站后端存储接口 /api/store 可访问。" : "读写未打通，请检查是否把文件夹授权给了 iCloud 云盘目录。"));
  }
  cloudReport(steps.join("\n"));
  return false;
}
/* 移动端兜底：整包导出 / 整包导入（与云盘文件内容等价） */
function cloudExportBundle(){
  const data = { app:"zhiyue-tiku", version:2, updatedAt:new Date().toISOString(), papers:DB.papers, wrong:DB.wrong };
  download("智阅题库-" + new Date().toISOString().slice(0, 10) + ".json", JSON.stringify(data, null, 2), "application/json");
  toast("已导出。在「文件」App 里长按可移动到 iCloud 云盘 / " + cloudRootName(), "ok", 5200);
}
function cloudPickFile(accept){
  return new Promise(res => {
    const inp = document.createElement("input");
    inp.type = "file"; inp.accept = accept || ".json,application/json";
    inp.style.position = "fixed"; inp.style.left = "-9999px";
    document.body.appendChild(inp);
    inp.onchange = () => { const f = (inp.files && inp.files[0]) || null; setTimeout(() => inp.remove(), 100); res(f); };
    inp.click();
  });
}
async function cloudImportBundle(){
  const f = await cloudPickFile();
  if(!f) return false;
  try{
    const txt = await f.text();
    const data = JSON.parse(txt);
    let addedP = 0, addedW = 0;
    (data.papers || []).forEach(p => { if(p && p.id && !DB.papers.some(x => x.id === p.id)){ DB.papers.push(p); addedP++; } });
    (data.wrong || []).forEach(w => { const key = w.key || w.id; if(!DB.wrong.some(x => (x.key || x.id) === key)){ DB.wrong.push(w); addedW++; } });
    saveDB(true);
    toast("导入完成：新增 " + addedP + " 套试卷 / " + addedW + " 条错题", "ok");
    return true;
  }catch(e){ toast("导入失败：" + e.message, "bad", 4200); return false; }
}
let SYNC_TIMER = null;
function queueSyncUpload(){
  if(!cfg("sync.enabled") || !cfg("sync.auto")) return;
  if(cloudMode() === "file") return;
  clearTimeout(SYNC_TIMER);
  SYNC_TIMER = setTimeout(() => { syncUpload(false); }, 8000);
}
/* 网站后端为同步后端时：打开页面自动拉取后端数据；后端为空则把本地数据首次上传 */
async function serverSyncKickoff(){
  if(syncProvider() !== "server" || !cfg("sync.enabled")) return;
  try{
    if(!await davBackendReady()) return;
    const r = await syncDownload(false);
    const metaRaw = await Cloud.read("meta.json");
    if(!metaRaw && (DB.papers.length || DB.wrong.length)) await syncUpload(false);
    if(r && (r.addedP || r.addedW || r.studyChanged || r.v16Changed) && CUR.route !== "quiz"){ try{ render(); }catch(e){} }
  }catch(e){}
}
const AI_FMT = { openai:{ name:"通用兼容", defBase:"https://api.openai.com/v1" }, qwen:{ name:"qwen", defBase:"https://dashscope.aliyuncs.com/api/v1" }, deepseek:{ name:"deepseek", defBase:"https://api.deepseek.com/v1" } };
function aiBase(){ const f = cfg("ai.format") || "openai"; const b = String(cfg("ai.base") || "").trim().replace(/\/+$/,""); return b || (AI_FMT[f] || AI_FMT.openai).defBase; }
async function aiFetchModels(){
  const key = await vaultGetSecret("aiKey");
  if(!key){ toast("请先在设置「密钥与保险库」保存 API Key","warn",3600); go("settings"); return []; }
  const base = aiBase(); const f = cfg("ai.format") || "openai";
  const urls = [base + "/models"]; if(f !== "qwen") urls.push(base + "/v1/models");
  let lastErr = "";
  for(const u of urls){
    try{
      const r = await fetch(u, { headers:{ "Authorization":"Bearer " + key } });
      if(!r.ok){ lastErr = "HTTP " + r.status; continue; }
      const j = await r.json();
      const arr = j.data || j.models || [];
      const ids = arr.map(m => m.id || m.model_id || m.model || m.name).filter(Boolean);
      if(ids.length) return ids;
      lastErr = "返回中没有模型列表";
    }catch(e){ lastErr = e.message; }
  }
  toast("抓取模型列表失败：" + lastErr + "（跨域受限可改填中转 Base URL）","bad",4200);
  return [];
}
/* 送给 AI 的文本统一预处理：先解码 HTML 实体（&#12298;→《、&frasl;→⁄ 等）再剥标签。
   从 Word/WPS 导出的题库里书名号、分数横线常以实体形式存储，直接发给模型会被原样复述，
   AI 输出框里的特殊符号就成了乱码。 */
function decodeEnt(s){
  const t = String(s == null ? "" : s);
  if(t.indexOf("&") < 0) return t;
  const ta = document.createElement("textarea");
  ta.innerHTML = t;
  return ta.value;
}
function aiPromptText(s){
  return decodeEnt(s).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
}
function aiQuestionBlock(q, ctx){
  const L = [];
  L.push("【题型】" + typeName(q.type));
  L.push("【题干】" + aiPromptText(q.question));
  if(q.options && q.options.length) L.push("【选项】" + q.options.map((o,i) => LETTERS[i] + ". " + aiPromptText(o)).join(" / "));
  L.push("【参考答案】" + aiPromptText(displayAnswer(q)));
  if(q.explanation) L.push("【解析】" + aiPromptText(q.explanation));
  if(ctx && ctx.userAnswer != null && ctx.userAnswer !== "") L.push("【我的作答】" + (Array.isArray(ctx.userAnswer) ? aiPromptText(ctx.userAnswer.join("、")) : aiPromptText(ctx.userAnswer)));
  return L.join("\n");
}
async function readSSE(res, onData){
  const reader = res.body.getReader(); const dec = new TextDecoder(); let buf = "";
  for(;;){ const st = await reader.read(); if(st.done) break; buf += dec.decode(st.value, { stream:true });
    let idx; while((idx = buf.indexOf("\n")) >= 0){ const line = buf.slice(0, idx).trim(); buf = buf.slice(idx+1);
      if(line.indexOf("data:") !== 0) continue; const data = line.slice(5).trim(); if(data === "[DONE]") return; onData(data); } }
  const tail = buf.trim(); if(tail.indexOf("data:") === 0){ const d = tail.slice(5).trim(); if(d && d !== "[DONE]") onData(d); }
}
async function aiStream(messages, onDelta){
  const key = await vaultGetSecret("aiKey"); if(!key) throw new Error("未保存 API Key（设置 → 密钥与保险库）");
  const f = cfg("ai.format") || "openai"; const base = aiBase(); const model = String(cfg("ai.model") || "").trim();
  if(!model) throw new Error("未选择模型：请先在设置「抓取模型列表」");
  const temp = Number(cfg("ai.temperature")) || 0;
  let res;
  if(f === "qwen"){
    res = await fetch(base + "/services/aigc/text-generation/generation", { method:"POST",
      headers:{ "Authorization":"Bearer " + key, "Content-Type":"application/json", "X-DashScope-SSE":"enable" },
      body: JSON.stringify({ model:model, input:{ messages:messages }, parameters:{ result_format:"message", incremental_output:true, temperature:temp } }) });
    if(!res.ok) throw new Error("qwen API HTTP " + res.status + " " + (await res.text()).slice(0,180));
    await readSSE(res, data => { try{ const j = JSON.parse(data); const c = j.output && j.output.choices && j.output.choices[0]; const d = (c && c.message && c.message.content) || (j.output && j.output.text); if(d) onDelta(d); }catch(e){} });
    return;
  }
  res = await fetch(base + "/chat/completions", { method:"POST",
    headers:{ "Authorization":"Bearer " + key, "Content-Type":"application/json" },
    body: JSON.stringify({ model:model, messages:messages, stream:true, temperature:temp }) });
  if(!res.ok) throw new Error("API HTTP " + res.status + " " + (await res.text()).slice(0,180));
  await readSSE(res, data => { try{ const j = JSON.parse(data); const d = j.choices && j.choices[0] && j.choices[0].delta && j.choices[0].delta.content; if(d) onDelta(d); }catch(e){} });
}
/* ===== AI 对话持久化：同一道题再次打开可接着聊 ===== */
const AI_CHAT_KEEP = 60, AI_CHAT_MAX_MSGS = 40;
function aiChatKey(q){
  const flat = String((q && q.question) || "").replace(/<[^>]+>/g," ").replace(/\s+/g,"").slice(0,40);
  return String((q && q.id) || "") + "|" + flat;
}
function aiChatStore(){
  if(!DB.chats || typeof DB.chats !== "object" || Array.isArray(DB.chats)) DB.chats = {};
  return DB.chats;
}
function aiChatSave(key, msgs){
  const st = aiChatStore();
  const clean = (msgs || []).filter(m => m && (m.role === "user" || m.role === "assistant") && m.content)
    .map(m => ({ role:m.role, content:String(m.content) }));
  if(!clean.length){ delete st[key]; saveDB(); return }
  st[key] = { at: Date.now(), msgs: clean.slice(-AI_CHAT_MAX_MSGS) };
  const keys = Object.keys(st);
  if(keys.length > AI_CHAT_KEEP){
    keys.sort((a,b) => (st[a].at || 0) - (st[b].at || 0));
    keys.slice(0, keys.length - AI_CHAT_KEEP).forEach(k => { delete st[k] });
  }
  saveDB();
}
function aiChatClear(key){ delete aiChatStore()[key]; saveDB(true) }

function openAIChat(q, ctx){
  const ckey = aiChatKey(q);
  const saved = aiChatStore()[ckey];
  const history = (saved && Array.isArray(saved.msgs)) ? saved.msgs.filter(m => m && (m.role === "user" || m.role === "assistant") && m.content) : [];
  const rounds = history.filter(m => m.role === "user").length;
  const sys = (cfg("ai.system") || "你是一位耐心的老师。") + "\n\n当前题目：\n" + aiQuestionBlock(q, ctx);
  const msgs = [ { role:"system", content:sys} ].concat(history.map(m => ({ role:m.role, content:String(m.content) })));
  modal({ title:"🤖 AI 讲解 · " + (ctx && ctx.label ? ctx.label : typeName(q.type)) + (rounds ? "（上次聊过 " + rounds + " 轮）" : ""), wide:true,
    body:'<div class="chat-box"><div class="chat-log" id="ai-log"></div>' +
      '<div class="chat-input"><textarea id="ai-in" placeholder="就这道题提问，例如：为什么选 B？Enter 发送，Shift+Enter 换行"></textarea>' +
      '<button class="btn p" id="ai-send">发送</button></div></div>',
    footer:'<span class="small muted" style="margin-right:auto">对话自动保存，下次打开同一道题可接着聊</span>' +
      '<button class="btn s" id="ai-clear">🧹 清空本对话</button>' });
  const log = document.getElementById("ai-log"), inp = document.getElementById("ai-in"), send = document.getElementById("ai-send");
  const bubble = (cls, text) => { const d = document.createElement("div"); d.className = "chat-msg " + cls; d.textContent = text; log.appendChild(d); log.scrollTop = log.scrollHeight; return d; };
  if(history.length){
    history.forEach(m => bubble(m.role === "user" ? "me" : "ai", m.content));
    bubble("sys", "已恢复上次的 " + rounds + " 轮对话，可继续追问，也可点右下角清空重来。");
  }else{
    bubble("sys", "已把题目、选项、参考答案与解析发给 AI，可直接追问。");
  }
  let busy = false;
  const ask = async (text) => {
    if(busy) return; busy = true; send.disabled = true;
    msgs.push({ role:"user", content:text }); bubble("me", text); aiChatSave(ckey, msgs);
    const ab = bubble("ai", "…"); let acc = "";
    try{
      await aiStream(msgs, d => { acc += d; ab.textContent = acc; log.scrollTop = log.scrollHeight; });
      if(!acc) ab.textContent = "（模型没有返回内容）";
      else { msgs.push({ role:"assistant", content:acc }); aiChatSave(ckey, msgs); }
    }catch(e){ ab.textContent = "⚠️ " + e.message; }
    busy = false; send.disabled = false; inp.focus();
  };
  send.onclick = () => { const t = inp.value.trim(); if(!t) return; inp.value = ""; ask(t); };
  inp.onkeydown = e => { if(e.key === "Enter" && !e.shiftKey){ e.preventDefault(); send.onclick(); } };
  const clr = document.getElementById("ai-clear");
  if(clr) clr.onclick = () => { aiChatClear(ckey); log.innerHTML = ""; msgs.length = 1; bubble("sys", "已清空这道题的对话记录。"); };
  setTimeout(() => inp.focus(), 60);
}

/* ===== AI 批改：填空题 / 大题 ===== */
function aiGradeEligible(q, r){
  if(!q) return false;
  if(q.type !== "fill" && q.type !== "short_answer") return false;
  const g = (S() && S().grading) || {};
  if(q.type === "fill" && !g.aiFill) return false;
  if(q.type === "short_answer" && !g.aiShort) return false;
  if(!r) return false;
  if(r.note === "未作答") return false;
  if(g.aiReviewMode !== "always" && r.correct === true) return false;
  return true;
}
async function aiChatOnce(messages){
  const key = await vaultGetSecret("aiKey"); if(!key) throw new Error("未保存 API Key（设置 → 密钥与保险库）");
  const f = cfg("ai.format") || "openai"; const base = aiBase(); const model = String(cfg("ai.model") || "").trim();
  if(!model) throw new Error("未选择模型：请先在设置「抓取模型列表」");
  const temp = Number(cfg("ai.temperature")) || 0;
  if(f === "qwen"){
    const res = await fetch(base + "/services/aigc/text-generation/generation", { method:"POST",
      headers:{ "Authorization":"Bearer " + key, "Content-Type":"application/json" },
      body: JSON.stringify({ model:model, input:{ messages:messages }, parameters:{ result_format:"message", temperature:temp } }) });
    if(!res.ok) throw new Error("qwen API HTTP " + res.status + " " + (await res.text()).slice(0,160));
    const j = await res.json();
    const c = j.output && j.output.choices && j.output.choices[0];
    return String((c && c.message && c.message.content) || (j.output && j.output.text) || "");
  }
  const res = await fetch(base + "/chat/completions", { method:"POST",
    headers:{ "Authorization":"Bearer " + key, "Content-Type":"application/json" },
    body: JSON.stringify({ model:model, messages:messages, stream:false, temperature:temp }) });
  if(!res.ok) throw new Error("API HTTP " + res.status + " " + (await res.text()).slice(0,160));
  const j = await res.json();
  const m = j.choices && j.choices[0] && (j.choices[0].message || j.choices[0].delta);
  return String((m && m.content) || j.output_text || "");
}
async function aiGradeOne(q, userAnswer, localR){
  const full = Number(localR && localR.full) || Number(q.score) || 5;
  const ua = aiPromptText(Array.isArray(userAnswer) ? userAnswer.join(" ／ ") : String(userAnswer == null ? "" : userAnswer));
  const sys = "你是一位严格的阅卷老师。只按指定格式输出，不写任何多余的话。";
  const user = [
    "请判断下面这份作答能否得分，并给出分数。",
    "",
    "【题型】" + typeName(q.type),
    "【题干】" + aiPromptText(q.question),
    "【参考答案】" + aiPromptText(displayAnswer(q)),
    "【满分】" + full + " 分",
    "【学生作答】" + (ua || "（空）"),
    "",
    "评分要求：",
    "1. 填空：意思正确即可，错别字、标点、语序不同不扣分；关键概念缺失或写错才判错。",
    "2. 大题：按要点给分，覆盖参考答案主要要点即为正确；只有套话、没有实质内容的判错。",
    "3. 只输出三行，不要任何前后缀或解释：",
    "判定：正确  或  判定：错误",
    "得分：数字（0 到 " + full + "，可带一位小数）",
    "理由：一句话，不超过 40 字"
  ].join("\n");
  const text = await aiChatOnce([ { role:"system", content:sys }, { role:"user", content:user } ]);
  return parseAIVerdict(text, full);
}
function parseAIVerdict(text, full){
  const t = String(text || "");
  const f = Number(full) || 5;
  let correct = null, score = null, reason = "";
  const mc = t.match(/判\s*定\s*[:：]?\s*(正确|错误|对|错)/);
  if(mc) correct = /正确|对/.test(mc[1]);
  const ms = t.match(/得\s*分\s*[:：]?\s*([0-9]+(?:\.[0-9]+)?)/);
  if(ms) score = Math.min(f, Math.max(0, parseFloat(ms[1])));
  const mr = t.match(/理\s*由\s*[:：]?\s*([\s\S]+)/);
  if(mr) reason = mr[1].trim().split("\n")[0].replace(/^[：:\s]+/,"").slice(0, 80);
  if(!reason){
    const line = t.split("\n").map(s => s.trim()).filter(s => s && !/^判\s*定|^得\s*分/.test(s))[0];
    if(line) reason = line.slice(0, 80);
  }
  if(score === null && correct !== null) score = correct ? f : 0;
  if(correct === null && score !== null) correct = score >= f * 0.6;
  if(score === null && correct === null) return null;
  return { correct: !!correct, score: score === null ? (correct ? f : 0) : score, reason: reason || "（AI 未给出理由）" };
}
function applyAIVerdict(d, v, full){
  if(!d) return d;
  const f = Number(full) || Number(d.full) || 5;
  let got = Number(v && v.score);
  if(!isFinite(got)) got = v && v.correct ? f : 0;
  got = Math.max(0, Math.min(f, Math.round(got * 10) / 10));
  let ok = !!(v && v.correct);
  if(ok && got < f * 0.6) got = Math.round(f * 0.6 * 10) / 10;
  if(!ok && got >= f * 0.6) got = Math.round(f * 0.5 * 10) / 10;
  d.full = f; d.got = got; d.ratio = f ? got / f : 0;
  d.correct = ok; d.needManual = false; d.partial = got > 0 && got < f;
  d.note = "🤖 AI 复核：" + ((v && v.reason) || (ok ? "判为正确" : "判为错误"));
  d.ai = true;
  return d;
}
function aiRecompute(res){
  if(!res || !Array.isArray(res.details)) return res;
  const ds = res.details;
  const sum = arr => arr.reduce((s, x) => s + (Number(x) || 0), 0);
  const r1 = n => Math.round(n * 10) / 10;
  res.fullScore = r1(sum(ds.map(d => d.full)));
  res.gotScore = r1(sum(ds.map(d => d.got)));
  const auto = ds.filter(d => !d.needManual);
  res.autoFull = r1(sum(auto.map(d => d.full)));
  res.autoGot = r1(sum(auto.map(d => d.got)));
  res.pending = ds.filter(d => d.needManual).length;
  res.correctCount = ds.filter(d => d.correct === true).length;
  res.wrongCount = ds.filter(d => d.correct === false).length;
  return res;
}
function aiProgressModal(total){
  const close = modal({ title:"🤖 AI 正在批改", closeOnBg:false, body:
    '<div class="alert info"><span class="ai">✨</span><div>已开启 AI 复核，机器判错的填空题与大题交给 AI 再看一遍，能救回「意思对但字面不同」的答案。共 <b>' + total + '</b> 题。</div></div>' +
    '<div class="small muted" id="ai-prog-txt" style="margin-top:.6rem">准备中…</div>' +
    '<div style="margin-top:.5rem;height:.45rem;background:var(--surface3);border-radius:99px;overflow:hidden">' +
    '<div id="ai-prog-bar" style="height:100%;width:0;background:var(--grad);transition:width .25s"></div></div>' });
  return {
    set(done, failed, total2, label){
      const t = document.getElementById("ai-prog-txt"), b = document.getElementById("ai-prog-bar");
      if(t) t.textContent = "进度 " + done + " / " + total2 + " · " + label + (failed ? "（失败 " + failed + " 题）" : "");
      if(b) b.style.width = Math.round(done / Math.max(1, total2) * 100) + "%";
    },
    close
  };
}
async function aiReviewPaper(questions, answers, res){
  if(!res || !Array.isArray(res.details)) return res;
  const cand = [];
  res.details.forEach((d, i) => { if(aiGradeEligible(stripDisplay(questions[i]), d)) cand.push(i); });
  if(!cand.length) return res;
  const key = await vaultGetSecret("aiKey");
  const model = String(cfg("ai.model") || "").trim();
  if(!key || !model){ toast("未配置 API Key 或模型，AI 复核已跳过", "warn", 3200); return res; }
  const prog = aiProgressModal(cand.length);
  let done = 0, failed = 0;
  for(const i of cand){
    prog.set(done, failed, cand.length, "第 " + (i+1) + " 题");
    try{
      const v = await aiGradeOne(stripDisplay(questions[i]), answers[i], res.details[i]);
      if(v) applyAIVerdict(res.details[i], v, Number(res.details[i].full) || Number(questions[i].score) || 5);
      else failed++;
    }catch(e){
      failed++;
      if(failed === 1) toast("AI 批改失败：" + e.message, "bad", 4200);
    }
    done++;
    prog.set(done, failed, cand.length, "已完成 " + done + " 题");
  }
  prog.close();
  aiRecompute(res);
  if(failed) toast("AI 复核结束，其中 " + failed + " 题未判定，按本地规则计分", "warn", 3800);
  else toast("AI 复核完成，共复核 " + cand.length + " 题", "ok", 2400);
  return res;
}
function syncCardHTML(){
  const p = syncProvider();
  const md = cloudMode();
  const targetTxt = p === "webdav"
    ? ("WebDAV · " + (davBase() || "未填地址") + " / " + davRootName() + "/")
    : (p === "server" ? "网站后端（本站服务器，自动保存）" : ("iCloud 云盘 / " + cloudRootName() + "/"));
  const pName = p === "webdav" ? "WebDAV 服务器" : (p === "server" ? "网站后端存储" : "iCloud 云盘");
  return '<div class="card pad" id="sync-card" style="margin-bottom:1rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">☁️ 云同步</h3>' +
    '<div class="kv-row"><span class="small muted">方式：<b>' + pName + '</b>　运行形态：<b id="sv-mode">' + esc(CLOUD_MODE_NAME[md] || md) + '</b></span></div>' +
    '<div class="kv-row"><span class="small muted" style="word-break:break-all">目标目录：<b>' + esc(targetTxt) + '</b></span></div>' +
    (p === "webdav" ? '<div class="kv-row"><input type="password" id="sv-pass" placeholder="WebDAV 密码 / 坚果云应用密码（保存后清空输入框）" autocomplete="off">' +
      '<button class="btn s p" id="sv-pass-save">保存密码</button><span id="sv-pass-st" class="small muted"></span></div>' : "") +
    '<div class="btn-group" style="margin-top:.5rem">' +
      '<button class="btn g" id="sv-test">🔌 测试连接</button>' +
      '<button class="btn p" id="sv-up">⬆ 上传同步</button>' +
      '<button class="btn" id="sv-down">⬇ 下载合并</button></div>' +
    '<div class="btn-group" style="margin-top:.4rem">' +
      ((p === "webdav" || p === "server") ? '<button class="btn" id="sv-list">📂 远端文件</button>' : '<button class="btn" id="sv-pick">📁 选择 iCloud 文件夹</button>') +
      '<button class="btn" id="sv-export">⬇ 导出全部文件</button><button class="btn" id="sv-import">⬆ 从文件导入</button>' +
      '<span id="sv-status" class="small muted"></span></div></div>';
}
function bindSyncCard(){
  const gid = id => document.getElementById(id);
  const say = t => { const s = gid("sv-status"); if(s) s.textContent = t; };
  const ps = gid("sv-pass-save");
  if(ps) ps.onclick = async () => {
    const v = gid("sv-pass").value.trim();
    if(!v){ toast("请先粘贴 WebDAV 密码", "warn"); return; }
    if(!await ensureUnlocked()) return;
    await vaultPutSecret("davPass", v);
    gid("sv-pass").value = "";
    const st = gid("sv-pass-st"); if(st) st.textContent = "已加密保存 ✓";
    toast("WebDAV 密码已保存到本机保险库", "ok");
  };
  const pk = gid("sv-pick");
  if(pk) pk.onclick = async () => {
    try{ await cloudPickDir(); say("已绑定文件夹：" + ((CLOUD_DIR && CLOUD_DIR.name) || "")); }
    catch(e){ if(e && e.name === "AbortError") return; toast("选择文件夹失败：" + e.message, "bad", 4200); }
  };
  const lb = gid("sv-list");
  if(lb) lb.onclick = async () => {
    say("列目录中…");
    try{
      const items = await Cloud.list("");
      say("远端 " + items.length + " 项");
      modal({ title: syncProvider() === "server" ? "网站后端数据" : ("远端文件（" + davRootName() + "/）"), body:'<div class="small" style="line-height:2">' + (items.length ? items.map(x => (x.kind === "directory" ? "📁 " : "📄 ") + esc(x.name)).join("<br>") : "空目录") + '</div>', footer:'<button class="btn g" data-cls>关闭</button>', closeOnBg:true });
    }catch(e){ say("列目录失败"); toast(e.message, "bad", 5200); }
  };
  const exb = gid("sv-export"); if(exb) exb.onclick = () => cloudExportBundle();
  const imb = gid("sv-import"); if(imb) imb.onclick = async () => { await cloudImportBundle(); };
  const t = gid("sv-test"); if(t) t.onclick = async () => { say("连接中…"); const ok = await syncTest(); say(ok ? "最近测试：成功" : "最近测试：失败"); };
  const up = gid("sv-up"); if(up) up.onclick = async () => {
    if(!await ensureUnlocked()) return;
    say("上传中…");
    const ok = await syncUpload(true);
    say(ok ? "最近上传：成功" : "最近上传：失败");
  };
  const dn = gid("sv-down"); if(dn) dn.onclick = async () => {
    if(!await ensureUnlocked()) return;
    say("下载中…");
    const r = await syncDownload(true);
    say(r ? ("最近下载：+" + r.addedP + " 卷 / +" + r.addedW + " 错题") : "最近下载：失败");
    if(r && (r.addedP || r.addedW)) rerenderSettings();
  };
}
function vaultCardHTML(){
  const has = vaultHas();
  return '<div class="card pad" style="margin-bottom:1rem"><h3 style="margin:0 0 .5rem;font-size:.95rem">🔑 密钥与保险库（本地加密）</h3>' +
    (VAULT.hasSubtle
      ? '<div class="alert info"><span class="ai">🔒</span><div>AI API Key 等本机敏感项经 <b>AES-GCM + PBKDF2（12 万次迭代）</b> 加密后存于本机 localStorage；主密码仅用于本机解锁，不上传、不导出。连续输错 5 次将锁定 30 秒。</div></div>'
      : '<div class="alert warn"><span class="ai">⚠️</span><div>当前环境不支持 Web Crypto（crypto.subtle），<b>无法提供真正的加密存储</b>，保险库的创建与保存已禁用。请通过 HTTPS 访问本页面，或更换现代浏览器后再保存密钥。</div></div>') +
    '<div class="kv-row"><span id="v-status" class="badge ' + (VAULT.key ? "ok" : "gray") + '">' + (VAULT.key ? "🔓 本会话已解锁" : (has ? "🔒 保险库已锁定" : "未创建保险库")) + '</span>' +
      (VAULT.key ? '<button class="btn s" id="v-lock">🔒 锁定</button>' : '<button class="btn s p" id="v-unlock">🔓 解锁 / 创建保险库</button>') +
      (has ? '<button class="btn s" id="v-chpw">✎ 修改主密码</button>' : "") + '</div>' +
    '<div class="kv-row"><input type="password" id="v-aikey" placeholder="AI API Key（填入后点保存，输入框随即清空）" autocomplete="off">' +
      '<button class="btn s p" id="v-aikey-save">保存 API Key</button><span id="v-aikey-st" class="small muted"></span></div>' +
    '<div class="kv-row"><button class="btn s g" id="v-models">⬇ 抓取模型列表</button>' +
      '<input type="text" id="v-model" list="v-models-dl" placeholder="模型名，如 gpt-4o-mini / qwen-plus / deepseek-chat" value="' + esc(cfg("ai.model")||"") + '"><datalist id="v-models-dl"></datalist></div>' +
    '';
}
function bindVaultCard(){
  const gid = id => document.getElementById(id);
  const st = gid("v-status");
  const refresh = () => { if(!st) return; st.className = "badge " + (VAULT.key ? "ok" : "gray"); st.textContent = VAULT.key ? "🔓 本会话已解锁" : (vaultHas() ? "🔒 保险库已锁定" : "未创建保险库"); };
  const ub = gid("v-unlock"); if(ub) ub.onclick = async () => { const ok = await ensureUnlocked(); toast(ok ? "保险库已解锁" : "解锁取消或失败", ok ? "ok" : "warn"); refresh(); };
  const lb = gid("v-lock"); if(lb) lb.onclick = () => { vaultLock(); toast("保险库已锁定","ok"); refresh(); };
  const cb = gid("v-chpw"); if(cb) cb.onclick = async () => {
    const old = await promptBox({ title:"修改主密码", label:"输入当前主密码", password:true }); if(old == null) return;
    if(!await vaultUnlock(old)){ toast("当前主密码错误","bad"); return; }
    const nw = await promptBox({ title:"修改主密码", label:"新主密码（至少 8 位）", password:true }); if(nw == null) return;
    if(String(nw).length < 8){ toast("主密码至少 8 位","warn"); return; }
    const secrets = (await vaultSecrets()) || {};
    if(!await vaultRekey(nw, secrets)){ toast("当前环境不支持加密，主密码未修改","warn"); return; }
    toast("主密码已修改","ok"); refresh();
  };
  const kas = gid("v-aikey-save"); if(kas) kas.onclick = async () => {
    const v = gid("v-aikey").value.trim(); if(!v){ toast("请先粘贴 API Key","warn"); return; }
    if(!await ensureUnlocked()) return;
    await vaultPutSecret("aiKey", v); gid("v-aikey").value = ""; gid("v-aikey-st").textContent = "已加密保存 ✓"; toast("API Key 已加密保存","ok");
  };
  const mb = gid("v-models"); if(mb) mb.onclick = async () => {
    mb.disabled = true; mb.textContent = "抓取中…";
    const ids = await aiFetchModels();
    mb.disabled = false; mb.textContent = "⬇ 抓取模型列表";
    if(ids.length){ const dl = gid("v-models-dl"); dl.innerHTML = ids.map(x => '<option value="' + esc(x) + '"></option>').join("");
      const mi = gid("v-model"); if(!mi.value) mi.value = ids[0];
      setCfg("ai.model", mi.value.trim()); toast("抓到 " + ids.length + " 个模型","ok"); }
  };
  const mi = gid("v-model"); if(mi) mi.onchange = () => setCfg("ai.model", mi.value.trim());
  refresh();
}
/* ========== 17.8 1.6.0 扩展：哈希 / ZIP / 资源 / 完整备份 / 去重检查 / 文档导入 / 智能组卷 / 报告知识点 / AI 分析 / 备考 / 通知 / 多标签 / 快捷键 ========== */
const APP_VERSION_WEB = "1.6.0";
const TAB_ID = "tab-" + Math.random().toString(36).slice(2) + Date.now().toString(36);
let ASSET_MEM = {};
let TAB_CHANNEL = null;
let PENDING_REMOTE_DB = false;
let AUTO_BACKUP_TIMER = null;
let NOTIFY_TIMER = null;
let BACKUP_CACHE = [];

/* ---------- 哈希（与 Swift 端一致） ---------- */
function utf8BytesWeb(str){ return new TextEncoder().encode(String(str)); }
function bytesUtf8Web(bytes){ return new TextDecoder("utf-8").decode(bytes); }
function fnv1a32ValueWeb(str){
  const b = utf8BytesWeb(str); let h = 2166136261 >>> 0;
  for(let i=0;i<b.length;i++){ h ^= b[i]; h = Math.imul(h, 16777619) >>> 0; }
  return h >>> 0;
}
function fnv1a32Web(str){ return fnv1a32ValueWeb(str).toString(16).padStart(8, "0"); }
const CRC_TABLE_WEB = (() => {
  const t = new Uint32Array(256);
  for(let i=0;i<256;i++){ let c=i; for(let k=0;k<8;k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1); t[i] = c >>> 0; }
  return t;
})();
function crc32Web(bytes){
  let c = 0xFFFFFFFF;
  for(let i=0;i<bytes.length;i++) c = (CRC_TABLE_WEB[(c ^ bytes[i]) & 0xFF] ^ (c >>> 8)) >>> 0;
  return (c ^ 0xFFFFFFFF) >>> 0;
}
function rotrWeb(x, n){ return ((x >>> n) | (x << (32 - n))) >>> 0; }
function sha256BytesWeb(bytes){
  const K = [0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
  let H = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
  const l = bytes.length; const bitLen = l * 8;
  const padLen = (((l + 9 + 63) >> 6) << 6);
  const msg = new Uint8Array(padLen); msg.set(bytes); msg[l] = 0x80;
  const dv = new DataView(msg.buffer);
  dv.setUint32(padLen - 4, bitLen >>> 0);
  dv.setUint32(padLen - 8, Math.floor(bitLen / 4294967296));
  const w = new Uint32Array(64);
  for(let off=0; off<padLen; off+=64){
    for(let i=0;i<16;i++) w[i] = dv.getUint32(off + i*4);
    for(let i=16;i<64;i++){
      const s0 = (rotrWeb(w[i-15],7) ^ rotrWeb(w[i-15],18) ^ (w[i-15] >>> 3)) >>> 0;
      const s1 = (rotrWeb(w[i-2],17) ^ rotrWeb(w[i-2],19) ^ (w[i-2] >>> 10)) >>> 0;
      w[i] = (w[i-16] + s0 + w[i-7] + s1) >>> 0;
    }
    let a=H[0],b=H[1],c=H[2],d=H[3],e=H[4],f=H[5],g=H[6],h=H[7];
    for(let i=0;i<64;i++){
      const S1 = (rotrWeb(e,6) ^ rotrWeb(e,11) ^ rotrWeb(e,25)) >>> 0;
      const ch = ((e & f) ^ ((~e) & g)) >>> 0;
      const t1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
      const S0 = (rotrWeb(a,2) ^ rotrWeb(a,13) ^ rotrWeb(a,22)) >>> 0;
      const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const t2 = (S0 + maj) >>> 0;
      h=g; g=f; f=e; e=(d+t1)>>>0; d=c; c=b; b=a; a=(t1+t2)>>>0;
    }
    H[0]=(H[0]+a)>>>0; H[1]=(H[1]+b)>>>0; H[2]=(H[2]+c)>>>0; H[3]=(H[3]+d)>>>0;
    H[4]=(H[4]+e)>>>0; H[5]=(H[5]+f)>>>0; H[6]=(H[6]+g)>>>0; H[7]=(H[7]+h)>>>0;
  }
  const out = new Uint8Array(32);
  for(let i=0;i<8;i++){ out[i*4]=(H[i]>>>24)&255; out[i*4+1]=(H[i]>>>16)&255; out[i*4+2]=(H[i]>>>8)&255; out[i*4+3]=H[i]&255; }
  return out;
}
function sha256HexBytesWeb(bytes){ return Array.from(sha256BytesWeb(bytes)).map(b => b.toString(16).padStart(2,"0")).join(""); }
function sha256HexWeb(str){ return sha256HexBytesWeb(utf8BytesWeb(str)); }

/* ---------- 字节 / Base64 ---------- */
function concatBytesWeb(parts){
  let total = 0; parts.forEach(p => total += p.length);
  const out = new Uint8Array(total); let off = 0;
  parts.forEach(p => { out.set(p, off); off += p.length; });
  return out;
}
function bytesToBase64Web(u8){
  let s = ""; const chunk = 0x8000;
  for(let i=0;i<u8.length;i+=chunk) s += String.fromCharCode.apply(null, u8.subarray(i, Math.min(u8.length, i+chunk)));
  return btoa(s);
}
function base64ToBytesWeb(b64){
  const bin = atob(String(b64).replace(/\s+/g, "")); const u = new Uint8Array(bin.length);
  for(let i=0;i<bin.length;i++) u[i] = bin.charCodeAt(i);
  return u;
}
function dataUrlToBytesWeb(d){
  const s = String(d||""); const i = s.indexOf(",");
  if(i < 0) return new Uint8Array(0);
  try{ return base64ToBytesWeb(s.slice(i+1)); }catch(e){ return new Uint8Array(0); }
}
function bytesToDataUrlWeb(u8, mime){ return "data:" + (mime || "application/octet-stream") + ";base64," + bytesToBase64Web(u8); }

/* ---------- ZIP（写出 STORE，读取 STORE / DEFLATE） ---------- */
function zipBuildWeb(entries){
  const enc = new TextEncoder(); const parts = []; const central = []; let offset = 0;
  const u16 = v => [v & 255, (v >>> 8) & 255];
  const u32 = v => [v & 255, (v >>> 8) & 255, (v >>> 16) & 255, (v >>> 24) & 255];
  const dosTime = 0, dosDate = 0x21;
  for(const e of entries){
    if(!e || !e.name) continue;
    const nameB = enc.encode(e.name); const data = e.data || new Uint8Array(0);
    const crc = crc32Web(data); const size = data.length; const localOff = offset;
    const head = new Uint8Array([].concat(u32(0x04034b50), u16(20), u16(0x0800), u16(0), u16(dosTime), u16(dosDate), u32(crc), u32(size), u32(size), u16(nameB.length), u16(0)));
    parts.push(head, nameB, data); offset += head.length + nameB.length + data.length;
    central.push({ nameB, crc, size, localOff });
  }
  const cdStart = offset;
  for(const c of central){
    const ch = new Uint8Array([].concat(u32(0x02014b50), u16(20), u16(20), u16(0x0800), u16(0), u16(dosTime), u16(dosDate), u32(c.crc), u32(c.size), u32(c.size), u16(c.nameB.length), u16(0), u16(0), u16(0), u16(0), u32(0), u32(c.localOff)));
    parts.push(ch, c.nameB); offset += ch.length + c.nameB.length;
  }
  const cdSize = offset - cdStart;
  const eocd = new Uint8Array([].concat(u32(0x06054b50), u16(0), u16(0), u16(central.length), u16(central.length), u32(cdSize), u32(cdStart), u16(0)));
  parts.push(eocd);
  return concatBytesWeb(parts);
}
async function inflateBytesWeb(bytes, mode){
  if(typeof DecompressionStream === "undefined") throw new Error("当前浏览器不支持解压（需要 DecompressionStream）");
  const ds = new DecompressionStream(mode || "deflate-raw");
  const ab = await new Response(new Blob([bytes]).stream().pipeThrough(ds)).arrayBuffer();
  return new Uint8Array(ab);
}
function zipSafePathWeb(name){
  if(!name || name.startsWith("/") || name.includes("\\") || name.indexOf("\0") >= 0) return false;
  return !name.split("/").some(p => p === ".." || p === "." || p === "");
}
async function zipReadWeb(bytes){
  if(bytes.length < 22) throw new Error("ZIP 文件过短");
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let eocd = -1;
  const minPos = Math.max(0, bytes.length - 22 - 65535);
  for(let i=bytes.length-22; i>=minPos; i--){
    if(bytes[i] === 0x50 && bytes[i+1] === 0x4b && bytes[i+2] === 0x05 && bytes[i+3] === 0x06){ eocd = i; break; }
  }
  if(eocd < 0) throw new Error("找不到 ZIP 目录结尾");
  const total = dv.getUint16(eocd + 10, true);
  const cdSize = dv.getUint32(eocd + 12, true);
  const cdOffset = dv.getUint32(eocd + 16, true);
  if(cdOffset + cdSize > bytes.length) throw new Error("ZIP 目录越界");
  const dec = new TextDecoder(); let pos = cdOffset; const out = {};
  for(let n=0;n<total;n++){
    if(dv.getUint32(pos, true) !== 0x02014b50) throw new Error("ZIP 目录项损坏");
    const method = dv.getUint16(pos + 10, true);
    const crc = dv.getUint32(pos + 16, true);
    const compSize = dv.getUint32(pos + 20, true);
    const uncompSize = dv.getUint32(pos + 24, true);
    const nameLen = dv.getUint16(pos + 28, true);
    const extraLen = dv.getUint16(pos + 30, true);
    const commentLen = dv.getUint16(pos + 32, true);
    const localOff = dv.getUint32(pos + 42, true);
    const name = dec.decode(bytes.subarray(pos + 46, pos + 46 + nameLen));
    pos += 46 + nameLen + extraLen + commentLen;
    if(name.endsWith("/")) continue;
    if(!zipSafePathWeb(name)) throw new Error("ZIP 非法路径：" + name);
    if(dv.getUint32(localOff, true) !== 0x04034b50) throw new Error("ZIP 本地头损坏：" + name);
    const lNameLen = dv.getUint16(localOff + 26, true);
    const lExtraLen = dv.getUint16(localOff + 28, true);
    const start = localOff + 30 + lNameLen + lExtraLen;
    const comp = bytes.subarray(start, start + compSize);
    let raw;
    if(method === 0) raw = comp.slice();
    else if(method === 8) raw = await inflateBytesWeb(comp, "deflate-raw");
    else throw new Error("ZIP 压缩方式不支持：" + method);
    if(crc32Web(raw) !== crc) throw new Error("ZIP CRC 校验失败：" + name);
    out[name] = raw;
  }
  return out;
}

/* ---------- IndexedDB：资源与备份 ---------- */
function idbOpenWeb(dbName, storeName, keyPath){
  return new Promise((resolve, reject) => {
    if(typeof indexedDB === "undefined"){ reject(new Error("当前环境不支持 IndexedDB")); return; }
    const req = indexedDB.open(dbName, 1);
    req.onupgradeneeded = () => { const db = req.result; if(!db.objectStoreNames.contains(storeName)) db.createObjectStore(storeName, { keyPath: keyPath }); };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error || new Error("IndexedDB 打开失败"));
  });
}
async function idbTxWeb(kind, mode, fn){
  const isAsset = kind === "assets";
  const db = await idbOpenWeb(isAsset ? "zhiyue_assets_v1" : "zhiyue_backups_v1", kind, isAsset ? "assetId" : "id");
  return new Promise((resolve, reject) => {
    const tx = db.transaction(kind, mode); const st = tx.objectStore(kind);
    let result; const req = fn(st);
    if(req && req.onsuccess !== undefined) req.onsuccess = () => { result = req.result; };
    tx.oncomplete = () => { db.close(); resolve(result); };
    tx.onerror = () => { db.close(); reject(tx.error || new Error("IndexedDB 操作失败")); };
  });
}
async function idbPutWeb(kind, obj){ return idbTxWeb(kind, "readwrite", st => st.put(obj)); }
async function idbGetWeb(kind, key){ return idbTxWeb(kind, "readonly", st => st.get(key)); }
async function idbAllWeb(kind){ return idbTxWeb(kind, "readonly", st => st.getAll()); }
async function idbDeleteWeb(kind, key){ return idbTxWeb(kind, "readwrite", st => st.delete(key)); }
async function idbClearWeb(kind){ return idbTxWeb(kind, "readwrite", st => st.clear()); }

/* ---------- 资源层 ---------- */
async function loadAssetsToMemWeb(){
  try{
    const all = await idbAllWeb("assets") || [];
    all.forEach(a => { if(a && a.assetId && a.dataUrl) ASSET_MEM[a.assetId] = a.dataUrl; });
  }catch(e){}
}
function assetExtWeb(mime){
  switch(String(mime||"").toLowerCase()){
    case "image/png": return "png";
    case "image/gif": return "gif";
    case "image/webp": return "webp";
    case "image/jpeg": case "image/jpg": return "jpg";
    case "image/svg+xml": return "svg";
    default: return "bin";
  }
}
function assetCategoryWeb(ownerType, role){ return (ownerType === "wrong_photo" || role === "answerPhoto") ? "answers" : ((ownerType === "question" || role === "questionImage" || role === "explanationImage") ? "questions" : "attachments"); }
function registerAssetWeb(opts){
  if(!DB.assets) DB.assets = { assetSchemaVersion:1, items:[] };
  if(!DB.assets.items) DB.assets.items = [];
  let bytes, dataUrl, mime = opts.mimeType || "image/jpeg";
  if(opts.bytes instanceof Uint8Array){ bytes = opts.bytes; dataUrl = bytesToDataUrlWeb(bytes, mime); }
  else if(opts.dataUrl){ dataUrl = opts.dataUrl; bytes = dataUrlToBytesWeb(dataUrl); const mm = /^data:([^;]+);/.exec(dataUrl); if(mm) mime = mm[1]; }
  else return null;
  if(!bytes || !bytes.length) return null;
  const sha = sha256HexBytesWeb(bytes);
  const originalName = opts.originalName || "";
  const existing = DB.assets.items.find(m => m && m.sha256 === sha && m.role === opts.role && (m.originalName || "") === originalName && (opts.ownerType !== "wrong_photo" || m.ownerRef === (opts.ownerRef || "")));
  if(existing){ ASSET_MEM[existing.assetId] = dataUrl; return existing; }
  const assetId = "asset-" + uid("a");
  const cat = opts.category || assetCategoryWeb(opts.ownerType || "attachment", opts.role || "attachment");
  const path = "assets/" + cat + "/" + assetId + "." + assetExtWeb(mime);
  const meta = { assetId, path, ownerType:opts.ownerType || "attachment", ownerRef:opts.ownerRef || "", role:opts.role || "attachment", mimeType:mime, size:bytes.length, sha256:sha, createdAt:isoNow(), originalName, width:0, height:0 };
  DB.assets.items.push(meta);
  ASSET_MEM[assetId] = dataUrl;
  idbPutWeb("assets", { assetId, dataUrl }).catch(()=>{});
  if(opts.persist !== false) saveDB();
  return meta;
}
function deleteAssetWeb(assetId){
  if(!DB.assets || !DB.assets.items) return;
  const i = DB.assets.items.findIndex(m => m && m.assetId === assetId);
  if(i < 0) return;
  DB.assets.items.splice(i, 1);
  delete ASSET_MEM[assetId];
  idbDeleteWeb("assets", assetId).catch(()=>{});
  saveDB();
}
function migrateLegacyAssetsWeb(){
  let changed = 0; const re = /data:image\/([a-zA-Z0-9.+-]+);base64,([A-Za-z0-9+/=\s]+)/g;
  DB.papers.forEach(p => {
    (p.questions || []).forEach(q => {
      [q.question, q.explanation].forEach(field => {
        if(!q[field] || String(q[field]).indexOf("data:image/") < 0) return;
        const before = q[field];
        q[field] = String(q[field]).replace(re, (m, fmt, b64) => {
          try{
            const bytes = base64ToBytesWeb(b64);
            if(!bytes.length) return m;
            const f = String(fmt).toLowerCase();
            const mime = f === "png" ? "image/png" : (f === "gif" ? "image/gif" : (f === "webp" ? "image/webp" : "image/jpeg"));
            const meta = registerAssetWeb({ bytes, mimeType:mime, ownerType:"question", ownerRef:qref(p.id, q.id || ""), role: field === "question" ? "questionImage" : "explanationImage", category:"questions", persist:false });
            return meta ? ("asset://" + meta.assetId) : m;
          }catch(e){ return m; }
        });
        if(q[field] !== before){ changed++; p.updatedAt = new Date().toISOString(); }
      });
    });
  });
  if(changed > 0){ saveDB(); toast("已把 " + changed + " 处内嵌图片转为本地资源","ok"); }
  return changed;
}

/* ---------- 1.6.0 规范化与合并 ---------- */
function defaultNotificationsWeb(){
  return { schemaVersion:1, updatedAt:isoNow(), rules:[
    { id:"daily_study", type:"daily_study", enabled:false, hour:20, minute:30, weekdays:[1,2,3,4,5,6,7], title:"今天还有学习任务", body:"" },
    { id:"due_review", type:"due_review", enabled:false, hour:8, minute:0, weekdays:[1,2,3,4,5,6,7], title:"有到期复习", body:"" },
    { id:"exam_countdown", type:"exam_countdown", enabled:false, hour:9, minute:0, weekdays:[1,2,3,4,5,6,7], title:"考试倒计时", body:"" },
    { id:"plan_incomplete", type:"plan_incomplete", enabled:false, hour:21, minute:0, weekdays:[1,2,3,4,5,6,7], title:"今日计划未完成", body:"" }
  ]};
}
function normalizeV16Web(){
  const d = defaultV16();
  DB.questionSchemaVersion = 1;
  if(!DB.settings) DB.settings = clone(DEFAULT_SETTINGS);
  DB.settings.ai = Object.assign({ format:"openai", base:"", model:"", temperature:0.3, shareHistory:false, system:DEFAULT_SETTINGS.ai.system }, DB.settings.ai || {});
  DB.settings.backup = Object.assign({ autoEnabled:false, keepCount:3 }, DB.settings.backup || {});
  if(!DB.assets || typeof DB.assets !== "object") DB.assets = d.assets;
  DB.assets.assetSchemaVersion = 1; if(!Array.isArray(DB.assets.items)) DB.assets.items = [];
  if(!DB.knowledge || typeof DB.knowledge !== "object") DB.knowledge = d.knowledge;
  DB.knowledge.knowledgeSchemaVersion = 1; if(!Array.isArray(DB.knowledge.points)) DB.knowledge.points = [];
  if(!DB.knowledge.links || typeof DB.knowledge.links !== "object") DB.knowledge.links = {};
  if(!Array.isArray(DB.aiAnalyses)) DB.aiAnalyses = [];
  if(!DB.examPlans || typeof DB.examPlans !== "object") DB.examPlans = d.examPlans;
  DB.examPlans.examPlanSchemaVersion = 1; if(!Array.isArray(DB.examPlans.plans)) DB.examPlans.plans = [];
  if(typeof DB.examPlans.activePlanId !== "string") DB.examPlans.activePlanId = "";
  DB.examPlans.plans.forEach(p => {
    if(!p.id) p.id = "exam-" + uid("e");
    if(!p.status) p.status = "active";
    if(!p.strategy) p.strategy = { reviewRatio:0.4, weakRatio:0.4, newRatio:0.2 };
    p.targetScore = +p.targetScore || 85; p.dailyMinutes = Math.max(5, +p.dailyMinutes || 60);
    if(!Array.isArray(p.knowledgePointIds)) p.knowledgePointIds = [];
    if(!p.createdAt) p.createdAt = isoNow(); if(!p.updatedAt) p.updatedAt = p.createdAt;
  });
  if(!DB.notifications || typeof DB.notifications !== "object") DB.notifications = defaultNotificationsWeb();
  if(!Array.isArray(DB.notifications.rules) || !DB.notifications.rules.length) DB.notifications = defaultNotificationsWeb();
  if(!DB.notifications.updatedAt) DB.notifications.updatedAt = isoNow();
  if(!DB.questionMerges || typeof DB.questionMerges !== "object") DB.questionMerges = {};
  if(!DB.importTemplates || typeof DB.importTemplates !== "object") DB.importTemplates = {};
  refreshActivePlanStatusesWeb();
}
function refreshActivePlanStatusesWeb(ts){
  const now = ts === undefined ? Date.now() : ts; let changed = false;
  const ep = DB.examPlans; if(!ep || !Array.isArray(ep.plans)) return false;
  ep.plans.forEach(p => {
    const d = examDateMsWeb(p.examAt);
    if((p.status === "active" || p.status === "paused") && d !== null && now > d){ p.status = "completed"; p.updatedAt = isoNow(); changed = true; }
  });
  if(ep.activePlanId){
    const active = ep.plans.find(p => p.id === ep.activePlanId);
    if(!active || activeEffectiveStatusWeb(active, now) !== "active"){
      const next = ep.plans.find(p => activeEffectiveStatusWeb(p, now) === "active");
      ep.activePlanId = next ? next.id : "";
      changed = true;
    }
  }
  return changed;
}
function examDateMsWeb(examAt){
  if(!examAt) return null;
  const s = String(examAt);
  let t = Date.parse(s);
  if(!isNaN(t)) return t;
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s.slice(0,10));
  if(m) return new Date(+m[1], +m[2]-1, +m[3], 0, 0, 0, 0).getTime();
  return null;
}
function activeEffectiveStatusWeb(p, ts){
  const now = ts === undefined ? Date.now() : ts;
  if(p.status === "archived") return "archived";
  if(p.status === "completed") return "completed";
  const d = examDateMsWeb(p.examAt);
  if(d !== null && now > d) return "completed";
  return p.status || "active";
}
function examDaysLeftForWeb(examAt, ts){
  const d = examDateMsWeb(examAt); if(d === null) return null;
  const now = new Date(ts === undefined ? Date.now() : ts);
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 0, 0, 0, 0);
  const e = new Date(d); const examDay = new Date(e.getFullYear(), e.getMonth(), e.getDate(), 0, 0, 0, 0);
  return Math.round((examDay.getTime() - today.getTime()) / 86400000);
}
function examPhaseWeb(daysLeft){
  if(daysLeft > 30) return { code:"foundation", label:"基础积累", strategy:{ reviewRatio:0.2, weakRatio:0.3, newRatio:0.5 } };
  if(daysLeft >= 15) return { code:"reinforce", label:"强化提升", strategy:{ reviewRatio:0.3, weakRatio:0.4, newRatio:0.3 } };
  if(daysLeft >= 7) return { code:"sprint", label:"模拟冲刺", strategy:{ reviewRatio:0.4, weakRatio:0.4, newRatio:0.2 } };
  if(daysLeft >= 1) return { code:"final", label:"考前回顾", strategy:{ reviewRatio:0.6, weakRatio:0.4, newRatio:0.0 } };
  if(daysLeft === 0) return { code:"exam_day", label:"考试当天", strategy:{ reviewRatio:0.5, weakRatio:0.5, newRatio:0.0 } };
  return { code:"finished", label:"已结束", strategy:{ reviewRatio:0, weakRatio:0, newRatio:0 } };
}
function activeExamPlanWeb(ts){
  const now = ts === undefined ? Date.now() : ts;
  const ep = DB.examPlans; if(!ep || !ep.activePlanId) return null;
  const p = ep.plans.find(x => x.id === ep.activePlanId);
  if(!p || activeEffectiveStatusWeb(p, now) !== "active") return null;
  return p;
}
function resolveRefWeb(ref, merges){
  let cur = String(ref || ""); const m = merges || DB.questionMerges || {}; const seen = new Set();
  for(let i=0;i<10;i++){
    const row = m[cur]; const next = row && row.newQuestionRef;
    if(!next || seen.has(next)) break;
    seen.add(cur); cur = next;
  }
  return cur;
}
function resolvedKnowledgeLinksWeb(){
  const out = {}; const links = (DB.knowledge && DB.knowledge.links) || {};
  Object.keys(links).forEach(ref => {
    const link = links[ref]; if(!link || !Array.isArray(link.knowledgePointIds) || !link.knowledgePointIds.length) return;
    const r = resolveRefWeb(ref);
    const ids = out[r] || [];
    link.knowledgePointIds.forEach(id => { if(!ids.includes(id)) ids.push(id); });
    out[r] = ids;
  });
  return out;
}
function v16MergeMergesWeb(local, remote){
  const out = Object.assign({}, local || {}); let changed = false;
  (remote || []).forEach(r => {
    if(!r || !r.oldQuestionRef || !r.newQuestionRef) return;
    const old = out[r.oldQuestionRef];
    if(old){ if(String(r.mergedAt || "") > String(old.mergedAt || "")){ out[r.oldQuestionRef] = r; changed = true; } }
    else { out[r.oldQuestionRef] = r; changed = true; }
  });
  return { map:out, changed };
}
function v16MergeKnowledgeWeb(local, remote){
  const out = { knowledgeSchemaVersion:1, points:(local.points || []).slice(), links:Object.assign({}, local.links || {}) }; let changed = false;
  (remote.points || []).forEach(rp => {
    if(!rp || !rp.id) return;
    const i = out.points.findIndex(p => p.id === rp.id);
    if(i >= 0){
      const lp = out.points[i]; const lu = Date.parse(lp.updatedAt) || 0; const ru = Date.parse(rp.updatedAt) || 0;
      if(ru > lu || (ru === lu && rp.deletedAt && !lp.deletedAt)){ out.points[i] = rp; changed = true; }
    } else { out.points.push(rp); changed = true; }
  });
  const rl = remote.links || {};
  Object.keys(rl).forEach(ref => {
    const link = rl[ref]; if(!ref || !link) return;
    const ll = out.links[ref];
    if(ll){
      const lu = Date.parse(ll.updatedAt) || 0; const ru = Date.parse(link.updatedAt) || 0;
      if(ru > lu){ out.links[ref] = link; changed = true; }
      else if(ru === lu){
        const ids = (ll.knowledgePointIds || []).slice();
        (link.knowledgePointIds || []).forEach(id => { if(!ids.includes(id)) ids.push(id); });
        if(ids.length !== (ll.knowledgePointIds || []).length){ out.links[ref] = Object.assign({}, ll, { knowledgePointIds:ids }); changed = true; }
      }
    } else { out.links[ref] = link; changed = true; }
  });
  return { data:out, changed };
}
function v16MergeAnalysesWeb(local, remote){
  const out = (local || []).slice(); let changed = false;
  (remote || []).forEach(r => {
    if(!r || !r.id) return;
    const i = out.findIndex(a => a.id === r.id);
    if(i >= 0){ if((Date.parse(r.updatedAt)||0) > (Date.parse(out[i].updatedAt)||0)){ out[i] = r; changed = true; } }
    else { out.push(r); changed = true; }
  });
  if(out.length > 1000) out.splice(0, out.length - 1000);
  return { items:out, changed };
}
function v16MergeExamPlansWeb(local, remote){
  const out = { examPlanSchemaVersion:1, plans:(local.plans || []).slice(), activePlanId:local.activePlanId || "" }; let changed = false;
  (remote.plans || []).forEach(rp => {
    if(!rp || !rp.id) return;
    const i = out.plans.findIndex(p => p.id === rp.id);
    if(i >= 0){ if((Date.parse(rp.updatedAt)||0) > (Date.parse(out.plans[i].updatedAt)||0)){ out.plans[i] = rp; changed = true; } }
    else { out.plans.push(rp); changed = true; }
  });
  if(remote.activePlanId && remote.activePlanId !== out.activePlanId){
    const rp = out.plans.find(p => p.id === remote.activePlanId);
    const lp = out.plans.find(p => p.id === out.activePlanId);
    if(rp && (!lp || (Date.parse(rp.updatedAt)||0) > (Date.parse(lp.updatedAt)||0))){ out.activePlanId = remote.activePlanId; changed = true; }
    else if(rp && !lp){ out.activePlanId = remote.activePlanId; changed = true; }
  }
  return { data:out, changed };
}
function v16MergeAssetsWeb(local, remote){
  const out = { assetSchemaVersion:1, items:(local.items || []).slice() }; let changed = false;
  (remote.items || []).forEach(rm => {
    if(!rm || !rm.assetId) return;
    const i = out.items.findIndex(m => m.assetId === rm.assetId);
    if(i >= 0){ if(JSON.stringify(out.items[i]) !== JSON.stringify(rm)){ out.items[i] = rm; changed = true; } }
    else { out.items.push(rm); changed = true; }
  });
  return { index:out, changed };
}
/* ---------- 完整备份与恢复 ---------- */
function downloadBytesWeb(name, bytes, mime){
  try{
    const blob = new Blob([bytes], { type: mime || "application/octet-stream" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a"); a.href = url; a.download = name; document.body.appendChild(a); a.click();
    setTimeout(() => { try{ URL.revokeObjectURL(url); a.remove(); }catch(e){} }, 1500);
    return true;
  }catch(e){ toast("下载失败：" + e.message, "bad"); return false; }
}
function backupDataFilesWeb(assetIndex){
  const merges = Object.values(DB.questionMerges || {}).sort((a,b) => String(a.oldQuestionRef).localeCompare(String(b.oldQuestionRef)));
  return {
    "data/papers.json": DB.papers || [],
    "data/wrong.json": DB.wrong || [],
    "data/study.json": DB.study || defaultStudy(),
    "data/records.json": DB.records || [],
    "data/settings.json": DB.settings || clone(DEFAULT_SETTINGS),
    "data/chats.json": DB.chats || {},
    "data/attempts.json": {},
    "data/ai-analyses.json": DB.aiAnalyses || [],
    "data/assets.json": assetIndex || DB.assets || { assetSchemaVersion:1, items:[] },
    "data/knowledge.json": DB.knowledge || { knowledgeSchemaVersion:1, points:[], links:{} },
    "data/exam-plans.json": DB.examPlans || { examPlanSchemaVersion:1, plans:[], activePlanId:"" },
    "data/notifications.json": DB.notifications || defaultNotificationsWeb(),
    "data/question-merges.json": merges,
    "data/import-templates.json": DB.importTemplates || {}
  };
}
function buildBackupZipWeb(){
  try{ migrateLegacyAssetsWeb(); }catch(e){}
  const warnings = [];
  const manifestAssets = []; const assetEntries = []; const filteredItems = [];
  (DB.assets && DB.assets.items || []).slice().sort((a,b) => String(a.path).localeCompare(String(b.path))).forEach(meta => {
    if(!meta || !meta.assetId) return;
    if(!zipSafePathWeb(meta.path || "")){ warnings.push("跳过非法资源路径：" + meta.path); return; }
    const dUrl = ASSET_MEM[meta.assetId];
    if(!dUrl){ warnings.push("资源文件缺失，未写入备份：" + meta.assetId); return; }
    const bytes = dataUrlToBytesWeb(dUrl); if(!bytes.length){ warnings.push("资源为空，未写入备份：" + meta.assetId); return; }
    const sha = sha256HexBytesWeb(bytes);
    manifestAssets.push({ assetId:meta.assetId, path:meta.path, mimeType:meta.mimeType || "application/octet-stream", size:bytes.length, sha256:sha });
    assetEntries.push({ name:meta.path, data:bytes });
    filteredItems.push(meta);
  });
  const assetIndex = { assetSchemaVersion:1, items:filteredItems };
  const dataMap = backupDataFilesWeb(assetIndex);
  const dataEntries = Object.keys(dataMap).sort().map(name => ({ name, data:utf8BytesWeb(JSON.stringify(dataMap[name], null, 2)) }));
  const counts = {
    papers:(DB.papers || []).length, wrong:(DB.wrong || []).length, records:(DB.records || []).length,
    aiAnalyses:(DB.aiAnalyses || []).length, examPlans:(DB.examPlans && DB.examPlans.plans || []).length,
    knowledgePoints:(DB.knowledge && DB.knowledge.points || []).length, assets:manifestAssets.length
  };
  const manifest = {
    app:"zhiyue-tiku", backupSchemaVersion:1, backupId:"backup-" + uid("b"), createdAt:isoNow(), appVersion:APP_VERSION_WEB, platform:"html",
    data:{ version:3, questionSchemaVersion:1, counts },
    assets:manifestAssets,
    files:["manifest.json"].concat(dataEntries.map(e => e.name), assetEntries.map(e => e.name))
  };
  const manifestBytes = utf8BytesWeb(JSON.stringify(manifest, null, 2));
  const checksumMap = {};
  checksumMap["manifest.json"] = sha256HexBytesWeb(manifestBytes);
  dataEntries.forEach(e => { checksumMap[e.name] = sha256HexBytesWeb(e.data); });
  assetEntries.forEach(e => { checksumMap[e.name] = sha256HexBytesWeb(e.data); });
  const checksumBytes = utf8BytesWeb(JSON.stringify({ algorithm:"sha256", files:checksumMap }, null, 2));
  const entries = [{ name:"manifest.json", data:manifestBytes }, { name:"checksums.json", data:checksumBytes }].concat(dataEntries, assetEntries);
  return { bytes:zipBuildWeb(entries), manifest, warnings };
}
function backupFileNameWeb(){
  const d = new Date(); const p = n => String(n).padStart(2, "0");
  return "zhiyue-backup-" + d.getFullYear() + p(d.getMonth()+1) + p(d.getDate()) + "-" + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds()) + ".zip";
}
async function listBackupsWeb(){
  try{
    const all = await idbAllWeb("backups") || [];
    const list = all.map(b => ({ id:b.id, fileName:b.fileName, createdAt:b.createdAt, size:b.size, appVersion:b.appVersion, platform:b.platform, note:b.note, auto:!!b.auto, counts:b.counts || {} }));
    list.sort((a,b) => String(b.createdAt).localeCompare(String(a.createdAt)));
    BACKUP_CACHE = list;
    return list;
  }catch(e){ BACKUP_CACHE = []; return []; }
}
async function pruneAutoBackupsWeb(){
  try{
    const keep = Math.max(1, Math.min(20, +(DB.settings.backup && DB.settings.backup.keepCount) || 3));
    const all = await idbAllWeb("backups") || [];
    const autos = all.filter(b => b.auto).sort((a,b) => String(b.createdAt).localeCompare(String(a.createdAt)));
    for(const old of autos.slice(keep)){ await idbDeleteWeb("backups", old.id).catch(()=>{}); }
  }catch(e){}
}
async function createBackupWeb(auto, note){
  const built = buildBackupZipWeb();
  const fileName = backupFileNameWeb();
  const id = "backup-" + uid("b");
  const record = { id, fileName, createdAt:isoNow(), size:built.bytes.length, appVersion:APP_VERSION_WEB, platform:"html",
    note:note || (auto ? "自动备份" : "手动备份"), auto:!!auto, counts:built.manifest.data.counts, bytes:built.bytes };
  try{ await idbPutWeb("backups", record); }catch(e){ toast("备份保存到本机 IndexedDB 失败：" + e.message, "bad"); return null; }
  if(auto) await pruneAutoBackupsWeb();
  await listBackupsWeb();
  return { bytes:built.bytes, fileName, record, warnings:built.warnings, manifest:built.manifest };
}
let AUTO_BACKUP_BUSY = false;
async function maybeAutoBackupWeb(){
  if(!DB || !DB.settings || !DB.settings.backup || !DB.settings.backup.autoEnabled) return false;
  if(AUTO_BACKUP_BUSY) return false; AUTO_BACKUP_BUSY = true;
  try{
    const list = await listBackupsWeb();
    const today = localDayKey(Date.now());
    if(list.some(b => b.auto && localDayKey(Date.parse(b.createdAt) || 0) === today)) return false;
    const out = await createBackupWeb(true, "自动备份");
    if(out) toast("已自动备份（" + Math.round(out.bytes.length / 1024) + " KB）", "ok");
    return !!out;
  }catch(e){ return false; }
  finally{ AUTO_BACKUP_BUSY = false; }
}
function scheduleAutoBackupWeb(){
  if(!DB || !DB.settings || !DB.settings.backup || !DB.settings.backup.autoEnabled) return;
  clearTimeout(AUTO_BACKUP_TIMER);
  AUTO_BACKUP_TIMER = setTimeout(() => { maybeAutoBackupWeb(); }, 15000);
}
async function parseBackupZipWeb(bytes){
  const files = await zipReadWeb(bytes);
  if(!files["manifest.json"]) throw new Error("缺少 manifest.json");
  if(!files["checksums.json"]) throw new Error("缺少 checksums.json");
  let manifest, checksums;
  try{ manifest = JSON.parse(bytesUtf8Web(files["manifest.json"])); }catch(e){ throw new Error("manifest.json 无法解析"); }
  try{ checksums = JSON.parse(bytesUtf8Web(files["checksums.json"])); }catch(e){ throw new Error("checksums.json 无法解析"); }
  if(!manifest || manifest.app !== "zhiyue-tiku") throw new Error("不是智阅题库备份");
  if(!(manifest.backupSchemaVersion >= 1 && manifest.backupSchemaVersion <= 1)) throw new Error("备份版本不受支持：" + manifest.backupSchemaVersion);
  if(!checksums || checksums.algorithm !== "sha256" || !checksums.files) throw new Error("checksums.json 格式错误");
  if(checksums.files["manifest.json"] !== sha256HexBytesWeb(files["manifest.json"])) throw new Error("manifest.json 校验值不一致");
  for(const path of Object.keys(checksums.files).sort()){
    if(path === "checksums.json") continue;
    if(!files[path]) throw new Error("缺少文件：" + path);
    if(sha256HexBytesWeb(files[path]) !== checksums.files[path]) throw new Error("文件校验失败：" + path);
  }
  const req = ["data/papers.json", "data/wrong.json", "data/study.json", "data/records.json", "data/settings.json"];
  for(const f of req){
    if(!files[f]) throw new Error("缺少必要数据文件：" + f);
    try{ JSON.parse(bytesUtf8Web(files[f])); }catch(e){ throw new Error("JSON 格式错误：" + f); }
  }
  (manifest.assets || []).forEach(a => {
    if(!zipSafePathWeb(a.path)) throw new Error("非法资源路径：" + a.path);
    if(!files[a.path]) throw new Error("缺少资源文件：" + a.path);
    if(sha256HexBytesWeb(files[a.path]) !== a.sha256) throw new Error("资源校验失败：" + a.path);
  });
  function parseData(name, fallback){
    if(!files["data/" + name]) return fallback;
    return JSON.parse(bytesUtf8Web(files["data/" + name]));
  }
  const mergesArr = parseData("question-merges.json", []);
  const mergeMap = {}; (Array.isArray(mergesArr) ? mergesArr : []).forEach(m => { if(m && m.oldQuestionRef) mergeMap[m.oldQuestionRef] = m; });
  const payload = {
    papers: parseData("papers.json", []), wrong: parseData("wrong.json", []), study: parseData("study.json", {}),
    records: parseData("records.json", []), settings: parseData("settings.json", {}), chats: parseData("chats.json", {}),
    aiAnalyses: parseData("ai-analyses.json", []), assets: parseData("assets.json", { assetSchemaVersion:1, items:[] }),
    knowledge: parseData("knowledge.json", { knowledgeSchemaVersion:1, points:[], links:{} }),
    examPlans: parseData("exam-plans.json", { examPlanSchemaVersion:1, plans:[], activePlanId:"" }),
    notifications: parseData("notifications.json", defaultNotificationsWeb()),
    questionMerges: mergeMap, importTemplates: parseData("import-templates.json", {})
  };
  ((payload.assets && payload.assets.items) || []).forEach(meta => {
    if(!meta || !meta.path) return;
    if(!files[meta.path]) throw new Error("数据引用的资源缺失：" + meta.path);
    if(meta.sha256 && sha256HexBytesWeb(files[meta.path]) !== meta.sha256) throw new Error("数据资源校验失败：" + meta.path);
  });
  return { payload, manifest, files };
}
async function restoreBackupBytesWeb(bytes){
  let parsed;
  try{ parsed = await parseBackupZipWeb(bytes); }
  catch(e){ return { ok:false, message:"备份校验失败：" + e.message }; }
  const p = parsed.payload;
  try{
    await idbClearWeb("assets").catch(()=>{});
    ASSET_MEM = {};
    for(const meta of (p.assets && p.assets.items) || []){
      const b = parsed.files[meta.path]; if(!b) continue;
      const dataUrl = bytesToDataUrlWeb(b, meta.mimeType || "application/octet-stream");
      ASSET_MEM[meta.assetId] = dataUrl;
      await idbPutWeb("assets", { assetId:meta.assetId, dataUrl }).catch(()=>{});
    }
    const fresh = defaultDB();
    fresh.papers = p.papers || []; fresh.wrong = p.wrong || []; fresh.records = p.records || [];
    fresh.chats = p.chats || {}; fresh.settings = Object.assign(clone(DEFAULT_SETTINGS), p.settings || {});
    fresh.stats = (DB && DB.stats) || fresh.stats;
    fresh.study = normalizeStudy(p.study || {});
    fresh.aiAnalyses = p.aiAnalyses || []; fresh.assets = p.assets || { assetSchemaVersion:1, items:[] };
    fresh.knowledge = p.knowledge || { knowledgeSchemaVersion:1, points:[], links:{} };
    fresh.examPlans = p.examPlans || { examPlanSchemaVersion:1, plans:[], activePlanId:"" };
    fresh.notifications = p.notifications || defaultNotificationsWeb();
    fresh.questionMerges = p.questionMerges || {}; fresh.importTemplates = p.importTemplates || {};
    for(const k of Object.keys(DB)) delete DB[k];
    Object.assign(DB, fresh);
    normalizeV16Web();
    saveDB(true);
    try{ scheduleNotificationsWeb(); }catch(e){}
    return { ok:true, message:"已从完整备份恢复 " + fresh.papers.length + " 套试卷 / " + fresh.wrong.length + " 条错题 / " + fresh.records.length + " 条记录 / " + ((fresh.assets && fresh.assets.items || []).length) + " 个资源" };
  }catch(e){ return { ok:false, message:"恢复失败：" + e.message }; }
}
/* ---------- 题目去重与数据检查（与 Swift 端同规则） ---------- */
const DEDUP_PUNCT = ".,;:!?，。；：！？、（）()【】[]《》<>{}「」『』“”‘’\"'";
const ANSWER_SEPS = "|,，、/;；";
function halfWidthWeb(s){
  let out = ""; const str = String(s || "");
  for(const ch of str){
    const c = ch.codePointAt(0);
    if(c >= 0xFF01 && c <= 0xFF5E) out += String.fromCodePoint(c - 0xFEE0);
    else if(c === 0x3000) out += " ";
    else out += ch;
  }
  return out;
}
function stripLeadingNumberWeb(s){
  return String(s || "").replace(/^第?[0-9一二三四五六七八九十]+[.、．)）题]\s*/, "");
}
function dedupNormalizeText(raw, stripNumber){
  let s = halfWidthWeb(raw).toLowerCase();
  if(stripNumber) s = stripLeadingNumberWeb(s);
  let out = "";
  for(const ch of s){ if(/\s/.test(ch) || DEDUP_PUNCT.includes(ch)) continue; out += ch; }
  return out;
}
function dedupNormalizeStem(raw){ return dedupNormalizeText(raw, true); }
function dedupStripOptPrefix(raw){
  let s = String(raw || "").trim(); const chars = Array.from(s);
  const first = chars[0] || "";
  const isAsciiAlnum = /^[A-Za-z0-9]$/.test(first);
  if(chars.length >= 3 && "（(".includes(chars[0]) && ")）".includes(chars[2]) && /^[A-Za-z0-9]$/.test(chars[1])){
    s = chars.slice(3).join("").trim();
  } else if(chars.length >= 2 && isAsciiAlnum && ".、．:：)）".includes(chars[1])){
    s = chars.slice(2).join("").trim();
  }
  return s;
}
function dedupNormalizeOptions(options){ return (options || []).map(o => dedupNormalizeText(dedupStripOptPrefix(o))).join("|"); }
function dedupNormalizeAnswer(answer, type){
  let out = "";
  for(const ch of halfWidthWeb(answer).toLowerCase()){ if(/\s/.test(ch) || ANSWER_SEPS.includes(ch)) continue; out += ch; }
  if(type === "multi") out = Array.from(out).sort().join("");
  return out;
}
function bigramsWeb(s){
  const chars = Array.from(String(s || ""));
  if(chars.length < 2) return new Set(s ? [s] : []);
  const set = new Set(); for(let i=0;i<chars.length-1;i++) set.add(chars[i] + chars[i+1]);
  return set;
}
function diceWeb(a, b){
  if(a.size === 0 && b.size === 0) return 1;
  if(a.size === 0 || b.size === 0) return 0;
  let inter = 0; a.forEach(x => { if(b.has(x)) inter++; });
  return (2 * inter) / (a.size + b.size);
}
function findDuplicatesWeb(papers){
  const entries = [];
  (papers || []).forEach(p => (p.questions || []).forEach(q => {
    const stem = dedupNormalizeStem(q.question);
    const opts = dedupNormalizeOptions(q.options);
    const ans = dedupNormalizeAnswer(q.answer, q.type);
    const type = q.type || "single";
    const exactKey = stem + "\u0001" + type + "\u0001" + opts + "\u0001" + ans;
    entries.push({ ref:qref(p.id, q.id || ""), paperId:p.id, paperTitle:p.title || "", question:q, stem, stemBigrams:bigramsWeb(stem), optionsNorm:opts, optionsBigrams:bigramsWeb(opts), answerNorm:ans, type, exactKey });
  }));
  if(entries.length < 2) return [];
  const parent = entries.map((_,i) => i);
  const find = x => { while(parent[x] !== x){ parent[x] = parent[parent[x]]; x = parent[x]; } return x; };
  const union = (a,b) => { const ra=find(a), rb=find(b); if(ra !== rb) parent[Math.max(ra,rb)] = Math.min(ra,rb); };
  const buckets = {};
  entries.forEach((e,i) => { (buckets[e.exactKey] = buckets[e.exactKey] || []).push(i); });
  Object.values(buckets).forEach(list => { if(list.length > 1) for(let i=1;i<list.length;i++) union(list[0], list[i]); });
  const exactGroups = {}; const rootOf = entries.map((_,i) => find(i));
  entries.forEach((e,i) => { (exactGroups[rootOf[i]] = exactGroups[rootOf[i]] || []).push(i); });
  const makeItem = i => ({ ref:entries[i].ref, paperId:entries[i].paperId, paperTitle:entries[i].paperTitle, questionPreview:String(entries[i].question.question || "").slice(0,60), question:entries[i].question });
  const groups = [];
  Object.keys(exactGroups).forEach(root => {
    const list = exactGroups[root];
    if(list.length <= 1) return;
    const e0 = entries[list[0]];
    if(!e0.stem && !e0.optionsNorm && !e0.answerNorm) return;
    const items = list.map(makeItem).sort((a,b) => a.ref.localeCompare(b.ref));
    groups.push({ level:"exact", similarity:1, reason:["question_text_identical","options_identical","answer_identical","type_identical"], items });
  });
  const postings = {};
  entries.forEach((e,i) => e.stemBigrams.forEach(bg => { (postings[bg] = postings[bg] || []).push(i); }));
  const pairKeys = new Set(); const pairs = [];
  for(let i=0;i<entries.length;i++){
    const cand = new Set();
    entries[i].stemBigrams.forEach(bg => {
      const list = postings[bg]; if(!list || list.length > 200) return;
      list.forEach(j => { if(j !== i && rootOf[j] !== rootOf[i]) cand.add(j); });
    });
    Array.from(cand).sort((a,b) => a-b).forEach(j => {
      const a = Math.min(i,j), b = Math.max(i,j); const key = a + "|" + b;
      if(pairKeys.has(key)) return; pairKeys.add(key); pairs.push([a,b]);
    });
  }
  pairs.sort((x,y) => x[0] !== y[0] ? x[0]-y[0] : x[1]-y[1]);
  const seenGroupPairs = new Set();
  for(const [i,j] of pairs){
    const a = entries[i], b = entries[j];
    if(a.exactKey === b.exactKey) continue;
    if(a.stem === "" && b.stem === "") continue;
    const ga = rootOf[i], gb = rootOf[j]; if(ga === gb) continue;
    const gkey = ga < gb ? ga + "|" + gb : gb + "|" + ga;
    if(seenGroupPairs.has(gkey)) continue; seenGroupPairs.add(gkey);
    const stemDice = diceWeb(a.stemBigrams, b.stemBigrams);
    const optDice = diceWeb(a.optionsBigrams, b.optionsBigrams);
    const answerEq = a.answerNorm === b.answerNorm;
    const typeEq = a.type === b.type;
    let level = "", sim = stemDice, reason = [];
    if(stemDice >= 0.85 && optDice >= 0.75 && answerEq && typeEq){
      level = "high"; sim = stemDice * 0.6 + optDice * 0.4;
      reason = ["question_text_similar","options_similar","answer_identical","type_identical"];
    } else if(stemDice >= 0.72){
      level = "related"; sim = stemDice; reason = ["question_text_similar"];
      if(optDice >= 0.75) reason.push("options_similar");
      if(answerEq) reason.push("answer_identical");
      if(typeEq) reason.push("type_identical");
    } else continue;
    const items = [makeItem(i), makeItem(j)].sort((x,y) => x.ref.localeCompare(y.ref));
    groups.push({ level, similarity:Math.round(sim * 1e6) / 1e6, reason, items });
  }
  const rank = { exact:0, high:1, related:2 };
  groups.sort((x,y) => (rank[x.level] - rank[y.level]) || (y.similarity - x.similarity) || String(x.items[0].ref).localeCompare(String(y.items[0].ref)));
  return groups.map((g,idx) => ({ id:"dup-" + String(idx+1).padStart(3,"0"), items:g.items, similarity:g.similarity, level:g.level, reason:g.reason, status:"pending" }));
}

const MARKUP_ALLOWED_WEB = new Set(["br","b","strong","i","em","u","s","sub","sup","small","span","p","div","img","code","pre","hr","ul","ol","li","table","thead","tbody","tr","td","th","math","mi","mn","mo","msup","msub","mfrac","msqrt","mrow","annotation","semantics","mtext"]);
function assetRefsWeb(text){
  const out = []; const re = /asset:\/\/([A-Za-z0-9_-]+)/g; let m;
  while((m = re.exec(String(text || ""))) !== null){ if(!out.includes(m[1])) out.push(m[1]); }
  return out;
}
function unknownMarkupWeb(text){
  const out = []; const re = /<([A-Za-z][A-Za-z0-9-]*)/g; let m;
  while((m = re.exec(String(text || ""))) !== null){ const low = m[1].toLowerCase(); if(!MARKUP_ALLOWED_WEB.has(low) && !out.includes(low)) out.push(low); }
  return out;
}
function isInvalidTagWeb(tag){
  const t = String(tag || "").trim();
  if(!t || Array.from(t).length > 30) return true;
  return t.includes("<") || t.includes(">") || t.includes("\n") || t.includes("\r");
}
function answerLettersWeb(answer){
  const out = [];
  for(const ch of halfWidthWeb(answer).toUpperCase()){ if(/[A-Z]/.test(ch) && !out.includes(ch)) out.push(ch); }
  return out;
}
function checkDataWeb(){
  const issues = []; let seq = 0;
  const add = (code, severity, message, paper, ref, qid, fixable, assetId) => {
    seq++; issues.push({ id:code + "#" + seq, code, severity, message, paperId:paper ? paper.id : "", paperTitle:paper ? (paper.title || "") : "", questionRef:ref || "", questionId:qid || "", autoFixable:!!fixable, assetId:assetId || "" });
  };
  const papers = DB.papers || []; const wrong = DB.wrong || []; const records = DB.records || [];
  const merges = DB.questionMerges || {};
  const paperCounts = {}; papers.forEach(p => { paperCounts[p.id] = (paperCounts[p.id] || 0) + 1; });
  papers.forEach(p => { if(paperCounts[p.id] > 1) add("duplicate_paper_id", "error", "试卷 ID 重复：" + p.id, p); });
  const existing = new Set(); papers.forEach(p => (p.questions || []).forEach(q => existing.add(qref(p.id, q.id || ""))));
  const assetIds = new Set(((DB.assets && DB.assets.items) || []).map(m => m.assetId));
  const referenced = new Set();
  papers.forEach(p => {
    const qidCount = {}; (p.questions || []).forEach(q => { qidCount[q.id] = (qidCount[q.id] || 0) + 1; });
    const qidSeen = new Set();
    (p.questions || []).forEach(q => {
      const ref = qref(p.id, q.id || ""); const qid = q.id || "";
      if(qidCount[q.id] > 1 && qidSeen.has(q.id)) add("duplicate_question_id", "error", "同试卷题号重复：" + qid, p, ref, qid);
      qidSeen.add(q.id);
      if(!String(q.question || "").trim()) add("missing_question", "error", "题目缺少题干（题号 " + qid + "）", p, ref, qid);
      const ans = String(q.answer === undefined || q.answer === null ? "" : q.answer).trim();
      if(!ans) add("missing_answer", "error", "题目缺少答案（题号 " + qid + "）", p, ref, qid);
      else if(q.type === "single" || q.type === "multi"){
        const letters = answerLettersWeb(ans); const n = (q.options || []).length;
        if(!letters.length) add("answer_type_mismatch", "error", "选择题答案不是有效选项字母", p, ref, qid, true);
        else {
          const bad = letters.some(ch => ch.charCodeAt(0) - 65 >= n);
          if(bad) add(q.type === "single" ? "single_answer_out_of_range" : "multi_answer_out_of_range", "error", "答案超出选项范围（共 " + n + " 个选项）", p, ref, qid, true);
          if(q.type === "single" && letters.length > 1) add("answer_type_mismatch", "error", "单选题答案包含多个字母", p, ref, qid, true);
        }
      } else if(q.type === "judge"){
        const valid = ["true","false","a","b","t","f","1","0","对","错","正确","错误","√","×"];
        if(!valid.includes(halfWidthWeb(ans).toLowerCase())) add("answer_type_mismatch", "error", "判断题答案格式无法识别：" + ans, p, ref, qid);
      }
      if(!(+q.score > 0)) add("score_invalid", "warning", "分值 ≤ 0，应为正数", p, ref, qid, true);
      (q.tags || []).forEach(tag => { if(isInvalidTagWeb(tag)) add("invalid_tag", "warning", "标签格式异常：" + tag, p, ref, qid, true); });
      const text = String(q.question || "") + "\n" + String(q.explanation || "");
      assetRefsWeb(text).forEach(aid => {
        referenced.add(aid);
        if(!assetIds.has(aid) || !ASSET_MEM[aid]) add("missing_asset", "error", "题目引用的图片资源缺失：" + aid, p, ref, qid, false, aid);
      });
      const badTags = unknownMarkupWeb(text);
      if(badTags.length) add("unknown_markup", "warning", "包含无法识别的标记：<" + badTags.join("> <") + ">", p, ref, qid);
    });
  });
  wrong.forEach(w => {
    const q = w.question || {};
    assetRefsWeb(String(q.question || "") + "\n" + String(q.explanation || "")).forEach(aid => {
      referenced.add(aid);
      if(!assetIds.has(aid) || !ASSET_MEM[aid]) add("missing_asset", "error", "错题引用的图片资源缺失：" + aid, null, qref(w.paperId || "", q.id || ""), "", false, aid);
    });
  });
  records.forEach(r => (r.items || []).forEach(it => {
    const q = it.q || {};
    assetRefsWeb(String(q.question || "") + "\n" + String(q.explanation || "")).forEach(aid => {
      referenced.add(aid);
      if(!assetIds.has(aid) || !ASSET_MEM[aid]) add("missing_asset", "error", "答题记录引用的图片资源缺失：" + aid, null, qref(r.paperId || "", q.id || ""), "", false, aid);
    });
  }));
  ((DB.assets && DB.assets.items) || []).forEach(a => {
    if(!a || !a.assetId) return;
    if(!ASSET_MEM[a.assetId]) add("missing_asset", "error", "资源文件本地缺失：" + a.assetId + "（" + a.path + "）", null, "", "", false, a.assetId);
    if(!referenced.has(a.assetId)) add("orphan_asset", "warning", "资源未被任何题目或错题引用：" + a.assetId, null, "", "", true, a.assetId);
  });
  Object.keys(DB.study.userQuestionStates || {}).forEach(ref => { if(!existing.has(resolveRefWeb(ref, merges))) add("dangling_study_ref", "warning", "收藏/笔记/难度引用了不存在的题目：" + ref, null, ref, "", true); });
  Object.values(DB.study.collectionItems || {}).forEach(it => {
    if(!it || it.deletedAt) return;
    if(!existing.has(resolveRefWeb(it.questionRef, merges))) add("dangling_study_ref", "warning", "专题成员引用了不存在的题目：" + it.questionRef, null, it.questionRef, "", true);
  });
  Object.keys(DB.study.reviewStates || {}).forEach(ref => { if(!existing.has(resolveRefWeb(ref, merges))) add("dangling_review_ref", "warning", "复习状态引用了不存在的题目：" + ref, null, ref, "", true); });
  const eventRefSet = new Set();
  (DB.study.reviewEvents || []).forEach(e => { if(!existing.has(resolveRefWeb(e.questionRef, merges))) eventRefSet.add(e.questionRef); });
  Array.from(eventRefSet).sort().forEach(ref => add("dangling_review_ref", "warning", "复习事件引用了不存在的题目：" + ref, null, ref, "", true));
  Object.keys((DB.knowledge && DB.knowledge.links) || {}).forEach(ref => {
    const l = DB.knowledge.links[ref]; if(!l || !(l.knowledgePointIds || []).length) return;
    if(!existing.has(resolveRefWeb(ref, merges))) add("dangling_study_ref", "warning", "知识点关联引用了不存在的题目：" + ref, null, ref, "", true);
  });
  const rank = { error:0, warning:1, info:2 };
  issues.sort((a,b) => (rank[a.severity] - rank[b.severity]) || a.code.localeCompare(b.code) || a.id.localeCompare(b.id));
  return { issues, errorCount:issues.filter(x => x.severity === "error").length, warningCount:issues.filter(x => x.severity === "warning").length };
}
function applyDataFixWeb(issue){
  switch(issue.code){
    case "score_invalid": case "invalid_tag": case "answer_type_mismatch": case "single_answer_out_of_range": case "multi_answer_out_of_range": {
      const p = (DB.papers || []).find(x => x.id === issue.paperId); if(!p) return false;
      const q = (p.questions || []).find(x => x.id === issue.questionId); if(!q) return false;
      if(issue.code === "score_invalid"){ if(+q.score > 0) return false; q.score = 5; }
      else if(issue.code === "invalid_tag"){ const before = (q.tags || []).length; q.tags = (q.tags || []).filter(t => !isInvalidTagWeb(t)); if(q.tags.length === before) return false; }
      else {
        if(q.type !== "single" && q.type !== "multi") return false;
        const n = (q.options || []).length; let letters = answerLettersWeb(q.answer).filter(ch => ch.charCodeAt(0) - 65 < n);
        if(q.type === "single") letters = letters.slice(0, 1);
        if(!letters.length) return false;
        const fixed = letters.sort().join(""); if(fixed === String(q.answer || "")) return false; q.answer = fixed;
      }
      p.updatedAt = new Date().toISOString(); saveDB(true); return true;
    }
    case "orphan_asset": {
      if(!(DB.assets && DB.assets.items || []).some(m => m.assetId === issue.assetId)) return false;
      const used = isAssetReferencedWeb(issue.assetId); if(used) return false; deleteAssetWeb(issue.assetId); return true;
    }
    case "dangling_study_ref": {
      const ref = issue.questionRef; let changed = false;
      if(DB.study.userQuestionStates && DB.study.userQuestionStates[ref]){ delete DB.study.userQuestionStates[ref]; changed = true; }
      Object.keys(DB.study.collectionItems || {}).forEach(k => { const it = DB.study.collectionItems[k]; if(it && it.questionRef === ref && !it.deletedAt){ delete DB.study.collectionItems[k]; changed = true; } });
      if(DB.knowledge && DB.knowledge.links && DB.knowledge.links[ref]){ delete DB.knowledge.links[ref]; changed = true; }
      if(changed){ saveDB(true); return true; } return false;
    }
    case "dangling_review_ref": {
      const ref = issue.questionRef; let changed = false;
      if(DB.study.reviewStates && DB.study.reviewStates[ref]){ delete DB.study.reviewStates[ref]; changed = true; }
      const before = (DB.study.reviewEvents || []).length;
      DB.study.reviewEvents = (DB.study.reviewEvents || []).filter(e => e.questionRef !== ref);
      if(DB.study.reviewEvents.length !== before) changed = true;
      if(changed){ saveDB(true); return true; } return false;
    }
    default: return false;
  }
}
function isAssetReferencedWeb(assetId){
  const needle = "asset://" + assetId;
  for(const p of DB.papers || []) for(const q of p.questions || []) if(String(q.question || "").includes(needle) || String(q.explanation || "").includes(needle)) return true;
  for(const w of DB.wrong || []){ const q = w.question || {}; if(String(q.question || "").includes(needle) || String(q.explanation || "").includes(needle)) return true; }
  for(const r of DB.records || []) for(const it of r.items || []){ const q = it.q || {}; if(String(q.question || "").includes(needle) || String(q.explanation || "").includes(needle)) return true; }
  for(const a of DB.aiAnalyses || []){ const q = a.questionSnapshot || {}; if(String(q.question || "").includes(needle) || String(q.explanation || "").includes(needle)) return true; }
  return false;
}
function fixAllDataWeb(){
  let fixed = 0, failed = 0;
  const report = checkDataWeb();
  report.issues.filter(x => x.autoFixable).forEach(issue => { if(applyDataFixWeb(issue)) fixed++; else failed++; });
  return { fixed, failed };
}
function mergeDuplicateGroupWeb(group, keepRef){
  const keep = resolveRefWeb(keepRef);
  if(!group || !Array.isArray(group.items) || group.items.length < 2) return 0;
  if(!group.items.some(it => it.ref === keepRef || it.ref === keep)) return 0;
  const now = isoNow(); let mergedCount = 0;
  const merges = DB.questionMerges = DB.questionMerges || {};
  const kp = parseQRef(keep);
  for(const item of group.items || []){
    const oldRaw = item.ref; const old = resolveRefWeb(oldRaw);
    if(old === keep) continue;
    merges[oldRaw] = { oldQuestionRef:oldRaw, newQuestionRef:keep, mergedAt:now, reason:"user_confirmed" };
    if(old !== oldRaw) merges[old] = { oldQuestionRef:old, newQuestionRef:keep, mergedAt:now, reason:"user_confirmed" };
    // 用户状态
    const oldState = DB.study.userQuestionStates[old] || DB.study.userQuestionStates[oldRaw];
    if(oldState){
      let ns = DB.study.userQuestionStates[keep] ? studyMergeState(DB.study.userQuestionStates[keep], oldState) : Object.assign({}, oldState);
      ns.id = keep; if(kp){ ns.paperId = kp.paperId; ns.questionId = kp.questionId; }
      ns.updatedAt = now;
      if(!(ns.isFavorite || ns.difficulty || ns.note)) delete DB.study.userQuestionStates[keep];
      else DB.study.userQuestionStates[keep] = ns;
      delete DB.study.userQuestionStates[old]; delete DB.study.userQuestionStates[oldRaw];
    }
    // 专题
    Object.keys(DB.study.collectionItems || {}).forEach(key => {
      const ci = DB.study.collectionItems[key]; if(!ci || ci.deletedAt) return;
      if(ci.questionRef !== old && ci.questionRef !== oldRaw) return;
      const newKey = ci.collectionId + "|" + keep;
      const existing = DB.study.collectionItems[newKey];
      if(existing){ if(existing.deletedAt){ existing.deletedAt = null; existing.updatedAt = now; } }
      else DB.study.collectionItems[newKey] = { id:newKey, collectionId:ci.collectionId, questionRef:keep, addedAt:ci.addedAt || now, updatedAt:now, deletedAt:null };
      ci.deletedAt = now; ci.updatedAt = now;
    });
    // 复习
    (DB.study.reviewEvents || []).forEach(e => { if(e.questionRef === old || e.questionRef === oldRaw) e.questionRef = keep; });
    const keepEvents = (DB.study.reviewEvents || []).filter(e => e.questionRef === keep);
    const replayed = replayReviewEvents(keepEvents);
    if(replayed) DB.study.reviewStates[keep] = replayed;
    else if((DB.study.reviewStates[old] || DB.study.reviewStates[oldRaw]) && !DB.study.reviewStates[keep]){
      const st = Object.assign({}, DB.study.reviewStates[old] || DB.study.reviewStates[oldRaw]); st.questionRef = keep; st.updatedAt = now; DB.study.reviewStates[keep] = st;
    }
    delete DB.study.reviewStates[old]; delete DB.study.reviewStates[oldRaw];
    // 知识点
    const oldLink = (DB.knowledge.links || {})[old] || (DB.knowledge.links || {})[oldRaw];
    if(oldLink){
      const keepLink = DB.knowledge.links[keep];
      const ids = (keepLink && keepLink.knowledgePointIds || []).slice();
      (oldLink.knowledgePointIds || []).forEach(id => { if(!ids.includes(id)) ids.push(id); });
      const source = (keepLink && keepLink.source === "manual") || oldLink.source === "manual" ? "manual" : oldLink.source;
      DB.knowledge.links[keep] = { questionRef:keep, knowledgePointIds:ids, source:source || "manual", confidence:1, updatedAt:now };
      delete DB.knowledge.links[old]; delete DB.knowledge.links[oldRaw];
    }
    // 错题
    const keepPaper = (DB.papers || []).find(p => kp && p.id === kp.paperId);
    const keepQ = keepPaper && kp ? (keepPaper.questions || []).find(q => q.id === kp.questionId) : null;
    (DB.wrong || []).forEach(w => {
      if(qref(w.paperId || "", (w.question && w.question.id) || "") !== old && qref(w.paperId || "", (w.question && w.question.id) || "") !== oldRaw) return;
      if(kp){ w.paperId = kp.paperId; w.question.id = kp.questionId; }
      if(keepPaper) w.paperTitle = keepPaper.title;
      if(keepQ) w.question = clone(keepQ);
      w.updatedAt = now;
    });
    // 每日记录
    Object.keys(DB.study.dailyRecords || {}).forEach(date => {
      const rec = DB.study.dailyRecords[date]; if(!rec) return; let changed = false;
      const mapRef = x => (x === old || x === oldRaw) ? keep : x;
      const refs = Array.from(new Set((rec.refs || []).map(mapRef))).sort();
      if(JSON.stringify(refs) !== JSON.stringify(rec.refs || [])){ rec.refs = refs; rec.uniqueQuestionCount = Math.max(rec.uniqueQuestionCount || 0, refs.length); changed = true; }
      const rrefs = Array.from(new Set((rec.reviewRefs || []).map(mapRef))).sort();
      if(JSON.stringify(rrefs) !== JSON.stringify(rec.reviewRefs || [])){ rec.reviewRefs = rrefs; rec.reviewedCount = Math.max(rec.reviewedCount || 0, rrefs.length); changed = true; }
      if(changed) rec.updatedAt = now;
    });
    // 从原卷移除重复题
    const op = parseQRef(old);
    if(op){ const p = (DB.papers || []).find(x => x.id === op.paperId); if(p){ const before = (p.questions || []).length; p.questions = (p.questions || []).filter(q => q.id !== op.questionId); if(p.questions.length !== before) p.updatedAt = now; } }
    mergedCount++;
  }
  if(mergedCount > 0){ saveDB(true); }
  return mergedCount;
}
/* ---------- 文档导入（PDF / DOCX / XLSX） ---------- */
function splitListWeb(raw){
  const s = String(raw ?? "");
  for(const seps of [";；", "|｜", "\n,"]){
    if(Array.from(seps).some(c => s.includes(c))){
      return s.split(new RegExp("[" + seps.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "]")).map(x => x.trim()).filter(Boolean);
    }
  }
  const one = s.trim(); return one ? [one] : [];
}
function canonicalAnswerWeb(type, raw, options){
  const a = String(raw ?? "").trim();
  if(type === "single" || type === "multi"){
    if(!(options || []).length) return a;
    let letters = answerLettersWeb(a);
    if(!letters.length){
      const na = dedupNormalizeText(a);
      (options || []).forEach((o, i) => { if(dedupNormalizeText(dedupStripOptPrefix(o)) === na && i < 26) letters.push(String.fromCharCode(65 + i)); });
    }
    if(!letters.length) return a;
    if(type === "single") return letters.slice(0, 1).join("");
    return Array.from(new Set(letters)).sort().join("");
  }
  if(type === "judge"){
    const low = halfWidthWeb(a).toLowerCase().trim();
    if(["对","正确","true","t","√","a","1","yes"].includes(low)) return "true";
    if(["错","错误","false","f","×","x","b","0","no"].includes(low)) return "false";
    return a;
  }
  return a;
}
function labelValueWeb(line, labels){
  const t = line.trim();
  for(const l of labels){
    for(const sep of [":", "："]){
      if(t.startsWith(l + sep)) return { value:t.slice((l + sep).length).trim(), matched:true };
    }
    if(t.startsWith("【" + l + "】")) return { value:t.slice(l.length + 2).trim(), matched:true };
    if(t.startsWith("[" + l + "]")) return { value:t.slice(l.length + 2).trim(), matched:true };
  }
  return null;
}
function parseQuestionTextWeb(rawText, opts){
  opts = opts || {};
  const sourceFileId = opts.sourceFileId || "";
  const sourcePage = opts.sourcePage === undefined ? null : opts.sourcePage;
  const base = opts.sourceParagraphBase;
  const text = String(rawText || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n");
  const lines = text.split("\n");
  const drafts = []; let cur = null; let mode = "stem"; let paragraphIndex = 0;
  const qPatterns = [
    /^\s*第\s*[0-9一二三四五六七八九十]+\s*[题、.．:：]\s*(.*)$/,
    /^\s*[0-9]{1,4}\s*[.、．)）]\s*(.*)$/,
    /^\s*[（(]\s*[0-9]{1,4}\s*[）)]\s*(.*)$/,
    /^\s*[一二三四五六七八九十]+\s*[、.．]\s*(.*)$/,
    /^\s*【题目】\s*(.*)$/
  ];
  const optRe = /^\s*[（(]?\s*([A-Ha-h])\s*[\)）]?\s*[\.、．:：]\s*(.+)$/;
  const optLabelOnlyRe = /^\s*[（(]?\s*([A-Ha-h])\s*[\)）]?\s*[\.、．:：]\s*$/;
  const pushDraft = () => {
    if(!cur) return;
    cur.question = cur.question.trim(); cur.explanation = cur.explanation.trim(); cur.answer = cur.answer.trim();
    if(cur.question || cur.options.length){
      if(!cur.answer){ cur.confidence = Math.min(cur.confidence, 0.5); if(!cur.warnings.includes("未识别到答案，请手动填写")) cur.warnings.push("未识别到答案，请手动填写"); }
      drafts.push(cur);
    }
    cur = null;
  };
  for(const lineRaw of lines){
    paragraphIndex++;
    const line = lineRaw.trim();
    if(!line) continue;
    if(line.length <= 12 && line.includes("第") && line.includes("页") && line.includes("/")) continue;
    let matched = null;
    for(const re of qPatterns){ const m = re.exec(line); if(m){ matched = m[1] || ""; break; } }
    if(matched !== null){
      pushDraft();
      cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"",
        sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex,
        type:"single", question:matched, options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      if(!matched) cur.warnings.push("题干为空，请补充");
      mode = "stem"; continue;
    }
    const labelAns = labelValueWeb(line, ["参考答案","正确答案","答案"]);
    if(labelAns){
      if(!cur) cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"", sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex, type:"single", question:"", options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      cur.answer = labelAns.value; mode = "answer"; continue;
    }
    const labelExp = labelValueWeb(line, ["答案解析","解析","分析","详解"]);
    if(labelExp){
      if(!cur) cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"", sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex, type:"single", question:"", options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      cur.explanation = labelExp.value; mode = "explanation"; continue;
    }
    const labelTags = labelValueWeb(line, ["知识点","考点","标签"]);
    if(labelTags){
      if(!cur) cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"", sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex, type:"single", question:"", options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      splitListWeb(labelTags.value).forEach(t => { if(!cur.tags.includes(t)) cur.tags.push(t); });
      mode = "tags"; continue;
    }
    if(optLabelOnlyRe.test(line)){
      if(!cur) cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"", sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex, type:"single", question:"", options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      mode = "option"; continue;
    }
    const om = optRe.exec(line);
    if(om){
      if(!cur) cur = { draftId:"draft-" + uid("d"), sourceFileId, sourcePage, sourceSheet:"", sourceParagraph: base !== undefined && base !== null ? base + paragraphIndex : paragraphIndex, type:"single", question:"", options:[], answer:"", explanation:"", score:5, tags:[], assetIds:[], confidence:0.9, warnings:[] };
      cur.options.push(om[2].trim()); if(cur.options.length > 8) cur.options.pop();
      mode = "option"; if(cur.options.length === 1) cur.type = "single";
      continue;
    }
    if(!cur) continue;
    if(mode === "stem") cur.question += (cur.question ? "\n" : "") + line;
    else if(mode === "option"){ if(cur.options.length) cur.options[cur.options.length-1] += " " + line; }
    else if(mode === "answer") cur.answer += " " + line;
    else if(mode === "explanation") cur.explanation += (cur.explanation ? "\n" : "") + line;
    else if(mode === "tags") splitListWeb(line).forEach(t => { if(!cur.tags.includes(t)) cur.tags.push(t); });
    else cur.question += "\n" + line;
  }
  pushDraft();
  drafts.forEach(d => {
    if(!d.options.length){
      const a = d.answer.trim(); const low = a.toLowerCase();
      if(["对","错","正确","错误","true","false","t","f","√","×","a","b"].includes(low) && d.type === "single") d.type = "judge";
      else if(a && Array.from(a).length <= 24 && !a.includes("。") && !a.includes("；") && !a.includes(";")) d.type = "fill";
      else if(a) d.type = "short_answer";
    } else {
      const on = d.options.map(o => dedupNormalizeText(dedupStripOptPrefix(o)));
      const isJudge = on.length === 2 && (((on[0] === "正确" || on[0] === "对") && (on[1] === "错误" || on[1] === "错")) || ((on[1] === "正确" || on[1] === "对") && (on[0] === "错误" || on[0] === "错")));
      if(isJudge){ d.type = "judge"; d.options = []; }
      else d.type = answerLettersWeb(d.answer).length > 1 ? "multi" : "single";
    }
    d.answer = canonicalAnswerWeb(d.type, d.answer, d.options);
    if(!d.options.length && d.type === "single" && d.question.length > 0){
      d.type = "short_answer"; if(!d.warnings.includes("未识别到选项，已按简答题处理")) d.warnings.push("未识别到选项，已按简答题处理");
    }
    if(!d.answer && d.type === "judge") d.confidence = Math.min(d.confidence, 0.5);
  });
  return drafts;
}
function xmlLocalAll(root, name){ return Array.from(root.getElementsByTagName("*")).filter(el => (el.localName || el.nodeName.split(":").pop()) === name); }
function xmlChildrenByLocal(root, name){ return Array.from(root.childNodes || []).filter(n => n && n.nodeType === 1 && (n.localName || n.nodeName.split(":").pop()) === name); }
function parseXmlWeb(text){
  const doc = new DOMParser().parseFromString(text, "application/xml");
  if(doc.getElementsByTagName("parsererror").length) throw new Error("XML 解析失败");
  return doc;
}
async function parseDocxBytesWeb(bytes, fileName){
  let zip;
  try{ zip = await zipReadWeb(bytes); }catch(e){ return { format:"DOCX", drafts:[], warnings:[], error:"DOCX 读取失败：" + e.message } }
  const keys = Object.keys(zip); const lower = {}; keys.forEach(k => lower[k.toLowerCase()] = zip[k]);
  const docBytes = lower["word/document.xml"];
  if(!docBytes) return { format:"DOCX", drafts:[], warnings:[], error:"不是有效的 DOCX：缺少 word/document.xml" };
  let doc;
  try{ doc = parseXmlWeb(bytesUtf8Web(docBytes)); }catch(e){ return { format:"DOCX", drafts:[], warnings:[], error:"DOCX 正文解析失败" } }
  const paragraphs = []; const embeds = [];
  xmlLocalAll(doc, "p").forEach((pEl, pIdx) => {
    let text = "";
    const walk = el => {
      Array.from(el.childNodes || []).forEach(ch => {
        if(ch.nodeType !== 1) return;
        const name = ch.localName || ch.nodeName.split(":").pop();
        if(name === "t") text += ch.textContent || "";
        else if(name === "tab") text += "\t";
        else if(name === "br" || name === "cr") text += "\n";
        else if(name === "blip"){
          const rid = ch.getAttribute("r:embed") || ch.getAttributeNS("http://schemas.openxmlformats.org/officeDocument/2006/relationships", "embed") || ch.getAttribute("embed") || ch.getAttribute("r:link") || "";
          if(rid) embeds.push({ rid, paragraph:pIdx });
        }
        walk(ch);
      });
    };
    walk(pEl);
    paragraphs.push(text);
  });
  const text = paragraphs.join("\n");
  const drafts = parseQuestionTextWeb(text, { sourceFileId:fileName, sourceParagraphBase:0 });
  const rels = {};
  if(lower["word/_rels/document.xml.rels"]){
    try{
      const rd = parseXmlWeb(bytesUtf8Web(lower["word/_rels/document.xml.rels"]));
      xmlLocalAll(rd, "Relationship").forEach(r => { const id = r.getAttribute("Id"), tg = r.getAttribute("Target"); if(id && tg) rels[id] = tg; });
    }catch(e){}
  }
  const pendingImages = []; const seen = new Set(); const warnings = [];
  embeds.forEach(emb => {
    const target = rels[emb.rid]; if(!target) return;
    let path = target.startsWith("/") ? target.slice(1) : target;
    if(!path.toLowerCase().startsWith("word/")) path = "word/" + path;
    const parts = []; path.split("/").forEach(seg => { if(seg === ".."){ if(parts.length) parts.pop(); } else if(seg && seg !== ".") parts.push(seg); });
    const norm = parts.join("/").toLowerCase();
    const key = emb.paragraph + "|" + norm; if(seen.has(key)) return; seen.add(key);
    const data = lower[norm]; if(!data || !data.length) return;
    const ext = (norm.split(".").pop() || "").toLowerCase();
    const mime = ext === "png" ? "image/png" : (ext === "gif" ? "image/gif" : (ext === "webp" ? "image/webp" : "image/jpeg"));
    const pLine = emb.paragraph + 1; let targetIdx = 0; let found = false;
    drafts.forEach((d, i) => { if((d.sourceParagraph || 0) <= pLine){ targetIdx = i; found = true; } });
    if(!drafts.length) return;
    if(!found) targetIdx = 0;
    pendingImages.push({ draftIndex:targetIdx, bytes:data, mimeType:mime, name:norm.split("/").pop() });
  });
  if(pendingImages.length) warnings.push("已提取 " + pendingImages.length + " 张文档图片，关联到相邻题目，请在预览中确认");
  return { format:"DOCX", drafts, warnings, pendingImages, error: drafts.length ? null : "没有从 DOCX 中识别出题目：请确认题目带明确题号与选项，或改用粘贴导入" };
}
async function parseXlsxBytesWeb(bytes){
  let zip;
  try{ zip = await zipReadWeb(bytes); }catch(e){ return { sheets:[], error:"XLSX 读取失败：" + e.message } }
  const lower = {}; Object.keys(zip).forEach(k => lower[k.toLowerCase()] = zip[k]);
  if(!lower["xl/workbook.xml"]) return { sheets:[], error:"不是有效的 XLSX：缺少 xl/workbook.xml" };
  let wb;
  try{ wb = parseXmlWeb(bytesUtf8Web(lower["xl/workbook.xml"])); }catch(e){ return { sheets:[], error:"XLSX 工作簿解析失败" } }
  const sheetDefs = xmlLocalAll(wb, "sheet").map(el => ({ name:el.getAttribute("name") || "Sheet", rid:el.getAttribute("r:id") || el.getAttribute("id") || "" }));
  if(!sheetDefs.length) return { sheets:[], error:"XLSX 没有工作表" };
  const shared = [];
  if(lower["xl/sharedstrings.xml"]){
    try{
      const ss = parseXmlWeb(bytesUtf8Web(lower["xl/sharedstrings.xml"]));
      xmlLocalAll(ss, "si").forEach(si => { let t = ""; Array.from(si.getElementsByTagName("*")).forEach(el => { if((el.localName || el.nodeName.split(":").pop()) === "t") t += el.textContent || ""; }); shared.push(t); });
    }catch(e){}
  }
  const rels = {};
  if(lower["xl/_rels/workbook.xml.rels"]){
    try{
      const rd = parseXmlWeb(bytesUtf8Web(lower["xl/_rels/workbook.xml.rels"]));
      xmlLocalAll(rd, "Relationship").forEach(r => { const id = r.getAttribute("Id"), tg = r.getAttribute("Target"); if(id && tg) rels[id] = tg; });
    }catch(e){}
  }
  const colIndex = ref => { let n = 0; for(const ch of String(ref || "").toUpperCase()){ const c = ch.charCodeAt(0); if(c >= 65 && c <= 90) n = n * 26 + (c - 64); else if(c >= 48 && c <= 57) break; } return Math.max(0, n - 1); };
  const splitRef = ref => { const m = /^([A-Za-z]+)(\d+)$/.exec(String(ref || "")); if(!m) return null; return { col:colIndex(m[1]), row:Math.max(0, +m[2] - 1) }; };
  const sheets = [];
  sheetDefs.forEach((sd, si) => {
    let path = rels[sd.rid] || ("worksheets/sheet" + (si + 1) + ".xml");
    if(path.startsWith("/")) path = path.slice(1);
    if(!path.toLowerCase().startsWith("xl/")) path = "xl/" + path;
    const parts = []; path.split("/").forEach(seg => { if(seg === ".."){ if(parts.length) parts.pop(); } else if(seg && seg !== ".") parts.push(seg); });
    const data = lower[parts.join("/").toLowerCase()]; if(!data) return;
    let sh;
    try{ sh = parseXmlWeb(bytesUtf8Web(data)); }catch(e){ return; }
    const cells = {}; const merges = [];
    xmlLocalAll(sh, "row").forEach(rowEl => {
      const rAttr = rowEl.getAttribute("r"); const rowIdx = rAttr ? (+rAttr - 1) : Object.keys(cells).length;
      xmlLocalAll(rowEl, "c").forEach(cEl => {
        const ref = cEl.getAttribute("r") || ""; const type = cEl.getAttribute("t") || "";
        const parsedRef = splitRef(ref); const rIdx = parsedRef ? parsedRef.row : rowIdx; const cIdx = parsedRef ? parsedRef.col : 0;
        let val = "";
        if(type === "inlineStr"){
          Array.from(cEl.getElementsByTagName("*")).forEach(el => { if((el.localName || el.nodeName.split(":").pop()) === "t") val += el.textContent || ""; });
        } else {
          const vEl = xmlChildrenByLocal(cEl, "v")[0] || Array.from(cEl.getElementsByTagName("*")).find(el => (el.localName || el.nodeName.split(":").pop()) === "v");
          val = vEl ? (vEl.textContent || "") : "";
          if(type === "s"){ const idx = parseInt(val, 10); val = (idx >= 0 && shared[idx] !== undefined) ? shared[idx] : ""; }
          else if(type === "b") val = val === "1" ? "TRUE" : "FALSE";
        }
        cells[rIdx] = cells[rIdx] || {}; cells[rIdx][cIdx] = String(val).trim();
      });
    });
    xmlLocalAll(sh, "mergeCell").forEach(el => { const ref = el.getAttribute("ref"); if(ref) merges.push(ref); });
    const rowKeys = Object.keys(cells).map(x => +x); const maxRow = rowKeys.length ? Math.max.apply(null, rowKeys) + 1 : 0;
    let maxCol = 0; rowKeys.forEach(r => { const ks = Object.keys(cells[r]).map(x => +x); if(ks.length) maxCol = Math.max(maxCol, Math.max.apply(null, ks) + 1); });
    const rows = [];
    for(let r=0;r<maxRow;r++){ const row = new Array(maxCol).fill(""); const cr = cells[r] || {}; Object.keys(cr).forEach(c => { if(+c < maxCol) row[+c] = cr[c]; }); rows.push(row); }
    merges.forEach(ref => {
      const ps = ref.split(":"); if(ps.length !== 2) return; const a = splitRef(ps[0]), b = splitRef(ps[1]); if(!a || !b) return;
      if(a.row >= rows.length || a.col >= maxCol) return; const val = rows[a.row][a.col]; if(!val) return;
      const r1 = Math.min(a.row, b.row), r2 = Math.min(Math.max(a.row, b.row), rows.length - 1);
      const c1 = Math.min(a.col, b.col), c2 = Math.min(Math.max(a.col, b.col), maxCol - 1);
      for(let r=r1;r<=r2;r++) for(let c=c1;c<=c2;c++) if(!rows[r][c]) rows[r][c] = val;
    });
    sheets.push({ name:sd.name, rows });
  });
  return { sheets, error: sheets.length ? null : "XLSX 中没有可读取的工作表" };
}
const XLSX_FIELD_ALIASES = {
  question:["question","题目","题干","问题","内容","stem"],
  type:["type","题型","类型","题目类型"],
  options:["options","选项","选择项","选项列表"],
  answer:["answer","答案","正确答案","参考答案","标准答案"],
  explanation:["explanation","解析","答案解析","分析","说明"],
  tags:["tags","标签","知识点","考点","章节"],
  score:["score","分值","分数","得分"],
  id:["id","qid","no","编号","题号","序号"],
  paperTitle:["paper_title","papertitle","title","试卷标题","试卷名称","标题"],
  subject:["subject","科目","学科"]
};
function xlsxDefaultMappingWeb(headers){
  const out = {};
  (headers || []).forEach(h => {
    const low = String(h || "").trim().toLowerCase(); if(!low) return;
    if(low.length === 1 && /[a-h]/.test(low) && out["option" + low.toUpperCase()] === undefined){ out["option" + low.toUpperCase()] = h; return; }
    const fields = Object.keys(XLSX_FIELD_ALIASES);
    for(const field of fields){ if(out[field] !== undefined) continue; if(XLSX_FIELD_ALIASES[field].includes(low)){ out[field] = h; break; } }
  });
  return out;
}
function xlsxDraftsWeb(sheet, headerRow, mapping, fileName){
  const warnings = []; const drafts = [];
  if(!sheet || !sheet.rows || !sheet.rows.length) return { drafts, warnings:["工作表为空"] };
  const hr = headerRow || 0; const headers = (sheet.rows[hr] || []).map(h => String(h || "").trim());
  const map = (mapping && Object.keys(mapping).length) ? mapping : xlsxDefaultMappingWeb(headers);
  const colIdx = {};
  Object.keys(map).forEach(field => {
    const h = map[field]; if(!h) return;
    const i = headers.findIndex(x => x.toLowerCase() === String(h).toLowerCase());
    if(i >= 0) colIdx[field] = i;
  });
  if(colIdx.question === undefined) return { drafts, warnings:["表头映射里缺少「题目 / question」列，请手动指定"] };
  const cell = (row, field) => { const i = colIdx[field]; return (i !== undefined && row[i] !== undefined) ? String(row[i]).trim() : ""; };
  let skipped = 0;
  for(let r=hr+1; r<sheet.rows.length; r++){
    const row = sheet.rows[r]; if(!row || row.every(x => !String(x || "").trim())) continue;
    const stem = cell(row, "question"); if(!stem){ skipped++; continue; }
    let opts = [];
    const optCell = cell(row, "options");
    if(optCell) opts = splitListWeb(optCell).map(o => dedupStripOptPrefix(o)).filter(Boolean);
    else ["A","B","C","D","E","F","G","H"].forEach(ch => { const v = cell(row, "option" + ch); if(v) opts.push(dedupStripOptPrefix(v)); });
    let type = cell(row, "type").toLowerCase();
    const rawAns = cell(row, "answer");
    const warningsRow = [];
    if(!type) type = opts.length ? (answerLettersWeb(rawAns).length > 1 ? "multi" : "single") : "fill";
    else if(!TYPE_ORDER.includes(type)){ warningsRow.push("题型无法识别：" + type); type = opts.length ? "single" : "fill"; }
    let d = { draftId:"draft-" + uid("d"), sourceFileId:fileName, sourcePage:null, sourceSheet:sheet.name, sourceParagraph:r+1,
      type, question:stem, options:opts, answer:rawAns, explanation:cell(row, "explanation"),
      score:toNum(cell(row, "score"), 5) || 5, tags:splitListWeb(cell(row, "tags")), assetIds:[], confidence:0.9, warnings:warningsRow };
    if(!d.answer){ d.warnings.push("缺少答案"); d.confidence = Math.min(d.confidence, 0.5); }
    d.answer = canonicalAnswerWeb(d.type, d.answer, d.options);
    if(!opts.length && d.type === "single"){ d.type = "short_answer"; d.warnings.push("单选题但缺少选项，已按简答题处理"); }
    drafts.push(d);
  }
  if(skipped > 0) warnings.push("有 " + skipped + " 行缺少题干，已跳过");
  if(!drafts.length) warnings.push("没有解析出有效题目，请检查工作表与表头映射");
  return { drafts, warnings };
}
function bytesToLatin1Web(bytes){
  let s = ""; const chunk = 0x8000;
  for(let i=0;i<bytes.length;i+=chunk) s += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(bytes.length, i+chunk)));
  return s;
}
function decodePdfLiteralWeb(s){
  let out = ""; const str = String(s || "");
  for(let i=0;i<str.length;i++){
    const ch = str[i];
    if(ch !== "\\"){ out += ch; continue; }
    i++; if(i >= str.length) break;
    const n = str[i];
    if(n === "n") out += "\n"; else if(n === "r") out += "\r"; else if(n === "t") out += "\t";
    else if(n === "b") out += "\b"; else if(n === "f") out += "\f";
    else if(n === "(" || n === ")" || n === "\\") out += n;
    else if(n === "\n" || n === "\r"){ /* 续行 */ }
    else if(/[0-7]/.test(n)){ let oct = n; while(oct.length < 3 && i + 1 < str.length && /[0-7]/.test(str[i+1])){ i++; oct += str[i]; } out += String.fromCharCode(parseInt(oct, 8)); }
    else out += n;
  }
  return out;
}
function extractPdfTextFromStreamWeb(content){
  let out = ""; const re = /\[((?:[^\]\\]|\\.)*)\]\s*TJ|\(((?:\\.|[^\\()])*)\)\s*Tj|<([0-9A-Fa-f\s]+)>\s*Tj|(T\*|Td|TD|ET)/g;
  let m;
  while((m = re.exec(content)) !== null){
    if(m[1] !== undefined){
      const arr = m[1]; const sre = /\(((?:\\.|[^\\()])*)\)/g; let sm;
      while((sm = sre.exec(arr)) !== null) out += decodePdfLiteralWeb(sm[1]);
    } else if(m[2] !== undefined){ out += decodePdfLiteralWeb(m[2]); }
    else if(m[3] !== undefined){
      const hex = m[3].replace(/\s+/g, ""); let txt = "";
      try{ for(let i=0;i+1<hex.length;i+=2) txt += String.fromCharCode(parseInt(hex.slice(i, i+2), 16)); }catch(e){}
      out += txt;
    } else if(m[4] !== undefined){ out += "\n"; }
  }
  return out;
}
async function parsePdfBytesWeb(bytes, fileName){
  const s = bytesToLatin1Web(bytes);
  let pos = 0; let textAll = ""; let streams = 0;
  while(pos < s.length){
    const st = s.indexOf("stream", pos); if(st < 0) break;
    const es = s.indexOf("endstream", st); if(es < 0) break;
    const dict = s.slice(Math.max(0, st - 400), st);
    let start = st + 6; if(s[start] === "\r") start++; if(s[start] === "\n") start++;
    let end = es; while(end > start && (s[end-1] === "\n" || s[end-1] === "\r" || s[end-1] === " ")) end--;
    const raw = bytes.subarray(start, end);
    let contentBytes = null;
    if(/\/FlateDecode/.test(dict)){
      try{ contentBytes = await inflateBytesWeb(raw, "deflate"); }catch(e){ try{ contentBytes = await inflateBytesWeb(raw, "deflate-raw"); }catch(e2){ contentBytes = null; } }
    } else { contentBytes = raw; }
    if(contentBytes){
      streams++;
      try{ const txt = extractPdfTextFromStreamWeb(bytesToLatin1Web(contentBytes)); if(txt.trim()) textAll += "\n" + txt; }catch(e){}
    }
    pos = es + 9;
  }
  const text = textAll.replace(/[ \t]{2,}/g, " ").replace(/\n{3,}/g, "\n\n").trim();
  if(!text || text.length < 10){
    return { format:"PDF", drafts:[], warnings:[], pendingImages:[], error:"PDF 未提取到可用文字（可能是扫描件/图片 PDF）。网页端仅支持文字型 PDF；扫描件请用 iOS 端 Vision OCR 导入，或粘贴文本导入。" };
  }
  const drafts = parseQuestionTextWeb(text, { sourceFileId:fileName, sourcePage:null });
  const warnings = ["网页端 PDF 为基础文字提取：不解析扫描页与内嵌图片，复杂排版请重点校对"];
  if(!drafts.length) return { format:"PDF", drafts, warnings, error:"没有从 PDF 中识别出题目，请检查题号格式或改用粘贴文本导入" };
  return { format:"PDF", drafts, warnings, pendingImages:[], error:null };
}
function finalizeDraftImagesWeb(result){
  const drafts = result.drafts || [];
  (result.pendingImages || []).forEach((img, i) => {
    if(img.draftIndex < 0 || img.draftIndex >= drafts.length) return;
    const meta = registerAssetWeb({ bytes:img.bytes, mimeType:img.mimeType, ownerType:"import", ownerRef:(result.format || "doc") + ":" + i, role:"questionImage", category:"questions" });
    if(!meta) return;
    const d = drafts[img.draftIndex];
    if(!d.assetIds) d.assetIds = [];
    if(!d.assetIds.includes(meta.assetId)) d.assetIds.push(meta.assetId);
    const tag = '<img src="asset://' + meta.assetId + '">';
    if(!String(d.question || "").includes("asset://" + meta.assetId)) d.question = String(d.question || "") + "\n" + tag;
  });
  return drafts;
}
function applyDraftsWeb(drafts, title, subject, duration){
  const raw = [];
  (drafts || []).forEach(d => {
    const stem = String(d.question || "").trim(); if(!stem) return;
    raw.push({ type:d.type, question:stem, options:d.options || [], answer:d.answer || "", explanation:d.explanation || "", score:d.score || 5, tags:d.tags || [] });
  });
  if(!raw.length) return { added:0, questions:0, message:"没有可导入的题目：请检查题干是否为空" };
  const parsed = { papers:[{ title:String(title || "").trim() || "文档导入的试卷", duration:duration > 0 ? duration : 30, description:"由文档导入", raw }], warnings:[] };
  const papers = buildPapers(parsed);
  if(!papers.length) return { added:0, questions:0, message:"没有有效题目可导入" };
  papers.forEach(p => { if(subject) p.subject = subject; DB.papers.unshift(p); });
  saveDB(true);
  const qN = papers.reduce((n, p) => n + (p.questions || []).length, 0);
  const uniqWarn = Array.from(new Set(parsed.warnings || [])).slice(0, 8);
  let msg = "已导入 " + papers.length + " 套试卷 / " + qN + " 题";
  if(uniqWarn.length) msg += "；提示：" + uniqWarn.join("；");
  return { added:papers.length, questions:qN, message:msg, paperId:papers[0].id };
}
/* ---------- 智能组卷（与 Swift 端逐位一致） ---------- */
const SMART_DIFF_ORDER = ["easy","medium","hard"];
function mulberry32Web(seed){
  let a = seed >>> 0;
  return function(){
    a = (a + 0x6D2B79F5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1) >>> 0;
    t = ((t + Math.imul(t ^ (t >>> 7), t | 61)) ^ t) >>> 0;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
function smartPresetLabelWeb(name){
  return ({ weak:"薄弱强化", exam:"考试模拟", random:"随机练习", custom:"自定义" })[name] || "均衡练习";
}
function smartPresetWeb(name){
  if(name === "weak") return { preset:"weak", totalQuestions:20, totalScore:0, duration:30, mode:"practice", difficulty:{ easy:0.2, medium:0.4, hard:0.4 }, typeQuotas:{}, knowledgeWeights:{}, sources:["bank","wrong"], collectionId:"", avoidRecentlyCorrect:true, seed:"" };
  if(name === "exam") return { preset:"exam", totalQuestions:20, totalScore:0, duration:30, mode:"practice", difficulty:{ easy:0.2, medium:0.5, hard:0.3 }, typeQuotas:{}, knowledgeWeights:{}, sources:["bank"], collectionId:"", avoidRecentlyCorrect:true, seed:"" };
  if(name === "random") return { preset:"random", totalQuestions:20, totalScore:0, duration:30, mode:"practice", difficulty:{ easy:0.3, medium:0.4, hard:0.3 }, typeQuotas:{}, knowledgeWeights:{}, sources:["bank"], collectionId:"", avoidRecentlyCorrect:false, seed:"" };
  return { preset:"balanced", totalQuestions:20, totalScore:0, duration:30, mode:"practice", difficulty:{ easy:0.3, medium:0.4, hard:0.3 }, typeQuotas:{}, knowledgeWeights:{}, sources:["bank"], collectionId:"", avoidRecentlyCorrect:true, seed:"" };
}
function smartEffectiveDifficultyWeb(item){
  return SMART_DIFF_ORDER.includes(item.difficulty) ? item.difficulty : "medium";
}
function smartCandidatesWeb(items, strategy, merges){
  const sources = new Set(strategy.sources && strategy.sources.length ? strategy.sources : ["bank"]);
  const seen = new Set(); const out = [];
  (items || []).forEach(it => {
    let ok = false;
    if(sources.has("bank")) ok = true;
    else {
      if(sources.has("wrong") && it.hasWrong) ok = true;
      if(sources.has("favorite") && it.isFavorite) ok = true;
      if(sources.has("collection")){ if(!strategy.collectionId) ok = ok || (it.collectionIds || []).length > 0; else ok = ok || (it.collectionIds || []).includes(strategy.collectionId); }
      if(sources.has("review") && it.reviewState) ok = true;
    }
    if(!ok) return;
    const resolved = resolveRefWeb(it.ref, merges);
    if(seen.has(resolved)) return; seen.add(resolved);
    if(resolved === it.ref) out.push(it); else out.push(Object.assign({}, it, { ref:resolved }));
  });
  out.sort((a,b) => a.ref < b.ref ? -1 : (a.ref > b.ref ? 1 : 0));
  return out;
}
function smartFeaturesWeb(item, strategy, linkedIds, maxKW, now){
  const w = (item.hasWrong && !item.wrongMastered) ? Math.min(1, Math.max(0, item.wrongCount || 0) / 3) : 0;
  let d;
  if(item.difficulty === "hard") d = 1;
  else if(item.difficulty === "medium") d = 0.6;
  else if(item.difficulty === "easy") d = 0.2;
  else d = item.timesDone > 0 ? Math.max(0, Math.min(1, 1 - (item.correctRate || 0))) : 0.5;
  let r = 0;
  if(item.reviewState){
    const st = item.reviewState;
    if(isReviewOverdue(st, now)) r = 1;
    else if(isReviewDue(st, now)) r = 0.9;
    else { const nx = Date.parse(st.nextReviewAt) || 0; r = (nx - now) <= 7 * 86400000 ? 0.5 : 0.1; }
  }
  let k = 0;
  if(maxKW > 0.000001){
    let best = 0; (linkedIds || []).forEach(id => { const v = +(strategy.knowledgeWeights && strategy.knowledgeWeights[id]) || 0; if(v > best) best = v; });
    k = Math.max(0, Math.min(1, best / maxKW));
  }
  let days;
  if(!item.timesDone || !item.lastDoneAt) days = -1;
  else { const dt = typeof item.lastDoneAt === "number" ? item.lastDoneAt : (Date.parse(item.lastDoneAt) || 0); days = dt > 0 ? Math.max(0, (now - dt) / 86400000) : 0; }
  let n = days < 0 ? 1 : Math.min(1, days / 14);
  if(strategy.avoidRecentlyCorrect && item.lastCorrect === true && days >= 0 && days < 7) n *= 0.2;
  const raw = 0.35 * w + 0.25 * d + 0.20 * r + 0.10 * k + 0.10 * n;
  const score = Math.round(raw * 1000000) / 1000000;
  return { w, d, r, k, n, score };
}
function smartAllocateWeb(total, keys, weights){
  const out = {}; if(total <= 0 || !keys.length) return out;
  const vals = keys.map(k => Math.max(0, +(weights && weights[k]) || 0));
  const sum = vals.reduce((a,b) => a+b, 0); if(sum <= 0.000001) return out;
  let used = 0; const rems = [];
  keys.forEach((key, i) => {
    const exact = total * vals[i] / sum; const base = Math.floor(exact);
    out[key] = base; used += base; rems.push({ key, rem: exact - base, idx:i });
  });
  let left = total - used;
  const sorted = rems.slice().sort((a,b) => Math.abs(a.rem - b.rem) > 1e-12 ? (b.rem - a.rem) : (a.idx - b.idx));
  let idx = 0;
  while(left > 0 && sorted.length){ const key = sorted[idx % sorted.length].key; out[key] = (out[key] || 0) + 1; left--; idx++; }
  return out;
}
function smartWeightedSampleWeb(pool, count, weights, rng){
  const picked = []; let guard = 0;
  while(picked.length < count && pool.length && guard < 10000){
    guard++;
    let total = 0; pool.forEach(it => { total += Math.max(0.000001, (weights[it.ref] || 0) + 0.02); });
    const r = rng() * total; let acc = 0; let chosen = pool.length - 1;
    for(let i=0;i<pool.length;i++){ acc += Math.max(0.000001, (weights[pool[i].ref] || 0) + 0.02); if(r < acc){ chosen = i; break; } }
    picked.push(pool.splice(chosen, 1)[0]);
  }
  return picked;
}
function smartBuildWeb(strategyIn, opts){
  opts = opts || {};
  const now = opts.now === undefined ? Date.now() : opts.now;
  const merges = opts.merges || DB.questionMerges || {};
  const strategy = Object.assign({}, strategyIn);
  strategy.sources = Array.isArray(strategy.sources) && strategy.sources.length ? strategy.sources.slice() : ["bank"];
  strategy.difficulty = Object.assign({ easy:0.2, medium:0.5, hard:0.3 }, strategy.difficulty || {});
  strategy.typeQuotas = strategy.typeQuotas || {}; strategy.knowledgeWeights = strategy.knowledgeWeights || {};
  strategy.collectionId = strategy.collectionId || ""; strategy.avoidRecentlyCorrect = strategy.avoidRecentlyCorrect !== false;
  strategy.totalQuestions = Math.max(1, +strategy.totalQuestions || 20);
  strategy.totalScore = Math.max(0, +strategy.totalScore || 0);
  strategy.duration = Math.max(5, +strategy.duration || 30);
  strategy.mode = strategy.mode === "exam" ? "exam" : "practice";
  if(opts.forceSeed) strategy.seed = opts.forceSeed;
  if(!strategy.seed) strategy.seed = String(fnv1a32ValueWeb(String(Math.floor(now))));
  const seedNum = Number(strategy.seed);
  const seedValue = (/^\d+$/.test(String(strategy.seed)) && seedNum <= 4294967295) ? (seedNum >>> 0) : fnv1a32ValueWeb(String(strategy.seed));
  const rng = mulberry32Web(seedValue);
  const items = opts.items || searchItemsWeb();
  const pool = smartCandidatesWeb(items, strategy, merges);
  if(!pool.length) return null;
  const linkMap = resolvedKnowledgeLinksWeb();
  const maxKW = Math.max(0, ...Object.values(strategy.knowledgeWeights || {}).map(x => +x || 0));
  const scoreByRef = {}; const diffByRef = {};
  pool.forEach(it => {
    const f = smartFeaturesWeb(it, strategy, linkMap[it.ref] || [], maxKW, now);
    scoreByRef[it.ref] = f.score; diffByRef[it.ref] = smartEffectiveDifficultyWeb(it);
  });
  const total = Math.max(1, strategy.totalQuestions);
  const typeWeights = strategy.typeQuotas || {};
  const hasTypeQuota = Object.keys(typeWeights).some(k => (+typeWeights[k] || 0) > 0.000001);
  const selected = []; const selectedRefs = new Set();
  const pickBucket = (bucket, quota) => {
    if(quota <= 0) return [];
    let remaining = bucket.slice();
    const out = [];
    const dAlloc = smartAllocateWeb(quota, SMART_DIFF_ORDER, strategy.difficulty);
    SMART_DIFF_ORDER.forEach(dk => {
      let dPool = remaining.filter(it => diffByRef[it.ref] === dk).sort((a,b) => a.ref < b.ref ? -1 : (a.ref > b.ref ? 1 : 0));
      const want = Math.min(dAlloc[dk] || 0, dPool.length);
      if(want > 0){
        const got = smartWeightedSampleWeb(dPool, want, scoreByRef, rng);
        got.forEach(g => { out.push(g); const i = remaining.findIndex(x => x.ref === g.ref); if(i >= 0) remaining.splice(i, 1); });
      }
    });
    if(out.length < quota && remaining.length){
      remaining.sort((a,b) => a.ref < b.ref ? -1 : (a.ref > b.ref ? 1 : 0));
      const more = smartWeightedSampleWeb(remaining, quota - out.length, scoreByRef, rng);
      more.forEach(g => out.push(g));
    }
    return out;
  };
  if(hasTypeQuota){
    const allTypes = Array.from(new Set(pool.map(it => it.question.type || "single"))).sort();
    const tAlloc = smartAllocateWeb(total, allTypes, typeWeights);
    allTypes.forEach(t => {
      const bucket = pool.filter(it => (it.question.type || "single") === t && !selectedRefs.has(it.ref));
      const want = Math.min(tAlloc[t] || 0, bucket.length);
      const got = pickBucket(bucket, want);
      got.forEach(g => { selected.push(g); selectedRefs.add(g.ref); });
    });
    let left = total - selected.length;
    if(left > 0){
      for(const t of allTypes){
        if(left <= 0) break;
        const bucket = pool.filter(it => (it.question.type || "single") === t && !selectedRefs.has(it.ref));
        if(!bucket.length) continue;
        const got = pickBucket(bucket, Math.min(left, bucket.length));
        got.forEach(g => { selected.push(g); selectedRefs.add(g.ref); });
        left = total - selected.length;
      }
    }
  } else {
    const got = pickBucket(pool, total);
    got.forEach(g => { selected.push(g); selectedRefs.add(g.ref); });
  }
  if(selected.length < total){
    let rest = pool.filter(it => !selectedRefs.has(it.ref)).sort((a,b) => a.ref < b.ref ? -1 : (a.ref > b.ref ? 1 : 0));
    const more = smartWeightedSampleWeb(rest, total - selected.length, scoreByRef, rng);
    more.forEach(g => { selected.push(g); selectedRefs.add(g.ref); });
  }
  if(!selected.length) return null;
  selected.sort((a,b) => { const sa = scoreByRef[a.ref] || 0, sb = scoreByRef[b.ref] || 0; return sa !== sb ? sb - sa : (a.ref < b.ref ? -1 : (a.ref > b.ref ? 1 : 0)); });
  let scores = selected.map(it => Math.max(0.5, (+it.question.score > 0 ? +it.question.score : 5)));
  if(strategy.totalScore > 0 && scores.length){
    const n = scores.length; const sum = scores.reduce((a,b) => a+b, 0);
    if(strategy.totalScore >= 0.5 * n && sum > 0){
      const out = []; let used = 0;
      for(let i=0;i<n-1;i++){ const v = Math.max(0.5, Math.round((scores[i] * strategy.totalScore / sum) * 2) / 2); out.push(v); used += v; }
      const last = strategy.totalScore - used;
      if(last >= 0.5){ out.push(last); scores = out; }
    }
  }
  const qs = []; const refs = []; const typeCounts = {}; const diffCounts = {};
  selected.forEach((it, i) => {
    const q = Object.assign({}, it.question, { id:it.ref, score:scores[i] });
    qs.push(q); refs.push(it.ref);
    const t = q.type || "single"; typeCounts[t] = (typeCounts[t] || 0) + 1;
    const dk = diffByRef[it.ref] || "medium"; diffCounts[dk] = (diffCounts[dk] || 0) + 1;
  });
  const subjects = new Set(selected.map(it => it.subject || "").filter(Boolean));
  const title = opts.title || ("智能组卷 · " + smartPresetLabelWeb(strategy.preset) + "（" + qs.length + " 题）");
  const paper = { id:"tmp-" + uid("p"), title, description:"临时练习卷，不写回题库", duration:Math.max(5, strategy.duration), questions:qs };
  if(subjects.size === 1) paper.subject = Array.from(subjects)[0];
  const filter = Object.assign({}, opts.filter || {});
  if((!filter.subjects || !filter.subjects.length) && subjects.size === 1) filter.subjects = Array.from(subjects);
  const snapshot = { candidateCount:pool.length, selectedCount:qs.length, typeCounts, difficultyCounts:diffCounts, createdAt:isoNow(now) };
  const source = { kind:"smart", filters:filter, questionRefs:refs, collectionId:strategy.collectionId || "", smartStrategy:strategy, smartSnapshot:snapshot };
  return { paper, mode:strategy.mode, source, snapshot, strategy };
}
/* ---------- 知识点与学习报告 ---------- */
function activeKpsWeb(){ return ((DB.knowledge && DB.knowledge.points) || []).filter(k => k && !k.deletedAt).slice().sort((a,b) => String(a.name).localeCompare(String(b.name), "zh-CN")); }
function kpPointsForRefWeb(ref){
  const r = resolveRefWeb(ref); const links = (DB.knowledge && DB.knowledge.links) || {};
  const link = links[r] || links[ref]; if(!link) return [];
  const ids = new Set(link.knowledgePointIds || []);
  return activeKpsWeb().filter(k => ids.has(k.id));
}
function findKpByNameWeb(name){
  const n = String(name || "").trim().toLowerCase(); if(!n) return null;
  return activeKpsWeb().find(k => String(k.name || "").toLowerCase() === n || (k.aliases || []).some(a => String(a).toLowerCase() === n)) || null;
}
function addKpWeb(name, aliases, description, parentId){
  const n = String(name || "").trim(); if(!n) return null;
  const t = isoNow();
  const kp = { id:"kp-" + uid("k"), name:n, parentId:parentId || "", aliases:(aliases || []).map(x => String(x).trim()).filter(Boolean), description:description || "", createdAt:t, updatedAt:t, deletedAt:null };
  DB.knowledge.points.push(kp); saveDB(true); return kp;
}
function updateKpWeb(id, name, aliases, description, parentId){
  const kp = (DB.knowledge.points || []).find(k => k.id === id); if(!kp) return;
  const n = String(name || "").trim(); if(n) kp.name = n;
  kp.aliases = (aliases || []).map(x => String(x).trim()).filter(Boolean);
  kp.description = description || "";
  kp.parentId = parentId === id ? "" : (parentId || "");
  kp.updatedAt = isoNow(); saveDB(true);
}
function deleteKpWeb(id){
  const kp = (DB.knowledge.points || []).find(k => k.id === id); if(!kp) return;
  const t = isoNow(); kp.deletedAt = t; kp.updatedAt = t;
  (DB.knowledge.points || []).forEach(k => { if(k.parentId === id){ k.parentId = ""; k.updatedAt = t; } });
  Object.keys(DB.knowledge.links || {}).forEach(ref => {
    const l = DB.knowledge.links[ref]; if(!l) return;
    const ids = (l.knowledgePointIds || []).filter(x => x !== id);
    if(!ids.length) delete DB.knowledge.links[ref]; else if(ids.length !== (l.knowledgePointIds || []).length){ l.knowledgePointIds = ids; l.updatedAt = t; }
  });
  saveDB(true);
}
function setRefKpsWeb(ref, ids, source, confidence){
  const r = resolveRefWeb(ref); const active = new Set(activeKpsWeb().map(k => k.id));
  const clean = []; (ids || []).forEach(id => { if(active.has(id) && !clean.includes(id)) clean.push(id); });
  if(!clean.length){ delete DB.knowledge.links[r]; delete DB.knowledge.links[ref]; }
  else DB.knowledge.links[r] = { questionRef:r, knowledgePointIds:clean, source:source || "manual", confidence:confidence === undefined ? 1 : confidence, updatedAt:isoNow() };
  saveDB(true);
}
function linkTagsKpsWeb(ref){
  const hit = refQuestionWeb(ref); if(!hit) return 0;
  const tags = (hit.question.tags || []).map(t => String(t).trim()).filter(t => t && !isInvalidTagWeb(t));
  if(!tags.length) return 0;
  let ids = kpPointsForRefWeb(ref).map(k => k.id); let added = 0; const t = isoNow();
  tags.forEach(tag => {
    let kp = findKpByNameWeb(tag);
    if(!kp){ kp = { id:"kp-" + uid("k"), name:tag, parentId:"", aliases:[], description:"", createdAt:t, updatedAt:t, deletedAt:null }; DB.knowledge.points.push(kp); }
    if(!ids.includes(kp.id)){ ids.push(kp.id); added++; }
  });
  if(added > 0){ setRefKpsWeb(ref, ids, "tag", 0.6); }
  return added;
}
function confirmSuggestedKpWeb(ref, name){
  const n = String(name || "").trim(); if(!n) return null;
  let kp = findKpByNameWeb(n);
  if(!kp){ const t = isoNow(); kp = { id:"kp-" + uid("k"), name:n, parentId:"", aliases:[], description:"", createdAt:t, updatedAt:t, deletedAt:null }; DB.knowledge.points.push(kp); }
  const ids = kpPointsForRefWeb(ref).map(k => k.id); if(!ids.includes(kp.id)) ids.push(kp.id);
  setRefKpsWeb(ref, ids, "ai", 0.8);
  return kp.id;
}
function kpStatusLabelWeb(s){ return ({ mastered:"已掌握", basic:"基本掌握", needs_boost:"需要加强", weak:"薄弱" })[s] || "数据不足"; }

function recordTimeWeb(r){
  if(!r) return 0;
  const a = r.endTime !== undefined ? r.endTime : r.endAt;
  if(typeof a === "number") return a;
  const t = Date.parse(a || ""); return isNaN(t) ? 0 : t;
}
function buildReportWeb(period, ts){
  const now = ts === undefined ? Date.now() : ts;
  const merges = DB.questionMerges || {};
  const out = { period:period || "all", answeredCount:0, questionCount:0, accuracy:0, avgSeconds:0, progressDelta:0, hasProgress:false, daily:[], weekly:[], monthly:[], mastery:[], errorTypes:[], weakRefs:[] };
  let start = null, prevStart = null, prevEnd = null;
  if(period === "7d"){ start = now - 7*86400000; prevStart = now - 14*86400000; prevEnd = start; }
  else if(period === "30d"){ start = now - 30*86400000; prevStart = now - 60*86400000; prevEnd = start; }
  else { start = null; prevStart = now - 60*86400000; prevEnd = now - 30*86400000; }
  const inWin = (d, s, e) => d <= e && (s === null || d >= s);
  const existing = new Set();
  (DB.papers || []).forEach(p => (p.questions || []).forEach(q => existing.add(resolveRefWeb(qref(p.id, q.id || ""), merges))));
  const linkMap = resolvedKnowledgeLinksWeb();
  const reviewMap = {};
  Object.keys(DB.study.reviewStates || {}).forEach(ref => {
    const st = DB.study.reviewStates[ref]; const r = resolveRefWeb(ref, merges);
    if(!reviewMap[r] || (Date.parse(st.updatedAt) || 0) >= (Date.parse(reviewMap[r].updatedAt) || 0)) reviewMap[r] = st;
  });
  const wrongMap = {};
  (DB.wrong || []).forEach(w => {
    const r = resolveRefWeb(qref(w.paperId || "", (w.question && w.question.id) || ""), merges);
    if(!wrongMap[r] || (wrongMap[r].mastered && !w.mastered)) wrongMap[r] = w;
  });
  const refStats = {}; let totalGraded = 0, totalCorrect = 0, totalUsedSec = 0, prevGraded = 0, prevCorrect = 0;
  const distinctRefs = new Set();
  const pad2n = n => String(n).padStart(2, "0");
  const today = new Date(now); today.setHours(0,0,0,0);
  const addDays = (d, n) => { const x = new Date(d.getTime()); x.setDate(x.getDate() + n); return x; };
  const dayEnd = d => addDays(d, 1).getTime();
  const daily = []; for(let off=6; off>=0; off--){ const d = addDays(today, -off); daily.push({ key:localDayKey(d.getTime()), label:pad2n(d.getMonth()+1) + "-" + pad2n(d.getDate()), start:d.getTime(), end:dayEnd(d), answered:0, correct:0 }); }
  const wd = isoWeekday(now);
  const weekStartToday = addDays(today, -(wd - 1));
  const weekly = []; for(let off=7; off>=0; off--){ const s = addDays(weekStartToday, -7*off); const e = addDays(s, 7); weekly.push({ key:"W" + localDayKey(s.getTime()), label:pad2n(s.getMonth()+1) + "-" + pad2n(s.getDate()), start:s.getTime(), end:e.getTime(), answered:0, correct:0 }); }
  const monthly = []; const curMonth = new Date(now); curMonth.setDate(1); curMonth.setHours(0,0,0,0);
  for(let off=5; off>=0; off--){ const s = new Date(curMonth.getFullYear(), curMonth.getMonth() - off, 1, 0, 0, 0, 0); const e = new Date(s.getFullYear(), s.getMonth() + 1, 1, 0, 0, 0, 0); const key = s.getFullYear() + "-" + pad2n(s.getMonth()+1); monthly.push({ key, label:key, start:s.getTime(), end:e.getTime(), answered:0, correct:0 }); }
  const addBuckets = (d, correct) => {
    daily.forEach(b => { if(d >= b.start && d < b.end){ b.answered++; if(correct) b.correct++; } });
    weekly.forEach(b => { if(d >= b.start && d < b.end){ b.answered++; if(correct) b.correct++; } });
    monthly.forEach(b => { if(d >= b.start && d < b.end){ b.answered++; if(correct) b.correct++; } });
  };
  (DB.records || []).forEach(rec => {
    const d = recordTimeWeb(rec);
    const inCur = inWin(d, start, now); const inPrev = inWin(d, prevStart, prevEnd);
    if(!inCur && !inPrev) return;
    const refs = rec.source && Array.isArray(rec.source.questionRefs) ? rec.source.questionRefs : null;
    let recGraded = 0;
    (rec.items || []).forEach((it, i) => {
      const r = it.r || {}; if(typeof r.correct !== "boolean") return;
      const raw = refs && i < refs.length ? refs[i] : qref(rec.paperId || "", (it.q && it.q.id) || "");
      const ref = resolveRefWeb(raw, merges);
      if(inPrev){ prevGraded++; if(r.correct) prevCorrect++; }
      if(inCur){
        totalGraded++; if(r.correct) totalCorrect++; distinctRefs.add(ref);
        const s = refStats[ref] || (refStats[ref] = { attempts:0, correct:0 });
        s.attempts++; if(r.correct) s.correct++;
        recGraded++; addBuckets(d, r.correct);
      }
    });
    if(inCur && recGraded > 0) totalUsedSec += Math.max(0, +rec.usedSec || 0);
  });
  out.answeredCount = totalGraded; out.questionCount = distinctRefs.size;
  out.accuracy = totalGraded > 0 ? totalCorrect / totalGraded : 0;
  out.avgSeconds = totalGraded > 0 ? totalUsedSec / totalGraded : 0;
  if(prevGraded > 0 && totalGraded > 0){ out.hasProgress = true; out.progressDelta = out.accuracy - prevCorrect / prevGraded; }
  const conv = list => list.map(b => ({ key:b.key, label:b.label, answered:b.answered, correct:b.correct, accuracy:b.answered > 0 ? b.correct / b.answered : 0 }));
  out.daily = conv(daily); out.weekly = conv(weekly); out.monthly = conv(monthly);
  const ratingScore = { again:0, hard:0.4, good:0.8, easy:1.0 };
  const weakSet = new Set();
  activeKpsWeb().forEach(kp => {
    const linked = Array.from(existing).filter(ref => (linkMap[ref] || []).includes(kp.id)).sort();
    let attempts = 0, correct = 0; const doneSet = new Set();
    linked.forEach(ref => { const s = refStats[ref]; if(s){ attempts += s.attempts; correct += s.correct; doneSet.add(ref); } });
    const acc = attempts > 0 ? correct / attempts : 0;
    let reviewSum = 0, reviewN = 0, overdueN = 0; const reviewedRefs = new Set();
    linked.forEach(ref => {
      const s = reviewMap[ref]; if(!s || !s.lastReviewedAt) return;
      let v = ratingScore[s.lastRating] || 0;
      if(isReviewOverdue(s, now)){ v *= 0.5; overdueN++; } else if(isReviewDue(s, now)){ v *= 0.75; }
      reviewSum += v; reviewN++; reviewedRefs.add(ref);
    });
    const reviewScore = reviewN > 0 ? reviewSum / reviewN : 0;
    const coverage = linked.length ? doneSet.size / linked.length : 0;
    const mastery = Math.max(0, Math.min(1, 0.55 * acc + 0.25 * reviewScore + 0.20 * coverage));
    const sample = doneSet.size;
    let status;
    if(sample < 5) status = "insufficient";
    else if(mastery >= 0.85) status = "mastered";
    else if(mastery >= 0.70) status = "basic";
    else if(mastery >= 0.50) status = "needs_boost";
    else status = "weak";
    const overdueRatio = reviewedRefs.size ? overdueN / reviewedRefs.size : 0;
    let wrongN = 0, unmasteredN = 0;
    linked.forEach(ref => { const w = wrongMap[ref]; if(w){ wrongN++; if(!w.mastered) unmasteredN++; } });
    const wrongRatio = wrongN ? unmasteredN / wrongN : 0;
    const risk = Math.max(0, Math.min(1, 0.4 * overdueRatio + 0.35 * (1 - acc) + 0.25 * wrongRatio));
    out.mastery.push({ id:kp.id, name:kp.name, totalQuestions:linked.length, sampleCount:sample, accuracy:acc, reviewScore, coverage, mastery, status, risk, linkedRefs:linked });
    if(status === "weak") linked.forEach(r => weakSet.add(r));
  });
  out.mastery.sort((a,b) => a.mastery !== b.mastery ? a.mastery - b.mastery : String(a.name).localeCompare(String(b.name), "zh-CN"));
  out.weakRefs = Array.from(weakSet).sort();
  const errMap = {};
  (DB.aiAnalyses || []).forEach(a => {
    const d = Date.parse(a.createdAt) || 0; if(!inWin(d, start, now)) return;
    const t = a.userCorrectedType || analysisNormalizeTypeWeb(a.analysis && a.analysis.errorType);
    errMap[t] = (errMap[t] || 0) + 1;
  });
  out.errorTypes = Object.keys(errMap).map(t => ({ id:t, label:ANALYSIS_ERROR_LABELS[t] || "无法确定", count:errMap[t] })).sort((a,b) => a.count !== b.count ? b.count - a.count : a.id.localeCompare(b.id));
  return out;
}

/* ---------- AI 错题分析 ---------- */
const ANALYSIS_ERROR_LABELS = {
  concept_misunderstanding:"概念理解错误", knowledge_gap:"知识缺失", careless:"粗心", calculation_error:"计算错误",
  memory_error:"记忆错误", question_misread:"审题错误", reasoning_error:"推理错误", unknown:"无法确定"
};
const ANALYSIS_ERROR_TYPES = Object.keys(ANALYSIS_ERROR_LABELS);
function analysisNormalizeTypeWeb(raw){
  const s = String(raw || "").trim().toLowerCase();
  return ANALYSIS_ERROR_TYPES.includes(s) ? s : "unknown";
}
function questionHashWeb(q){
  const opts = (q.options || []).join("\u0001"); const tags = (q.tags || []).join(",");
  const raw = [q.type || "single", q.question || "", opts, q.answer === undefined || q.answer === null ? "" : String(q.answer), q.explanation || "", tags].join("\u0002");
  return fnv1a32Web(raw);
}
function analysisCacheKeyWeb(questionRef, question, userAnswer){
  return resolveRefWeb(questionRef) + "|" + questionHashWeb(question || {}) + "|" + String(userAnswer === undefined || userAnswer === null ? "" : userAnswer).trim();
}
function findAnalysisWeb(questionRef, question, userAnswer){
  const key = analysisCacheKeyWeb(questionRef, question, userAnswer);
  return (DB.aiAnalyses || []).find(a => analysisCacheKeyWeb(a.questionRef, a.questionSnapshot || question || {}, a.userAnswer) === key) || null;
}
function analysisSystemPromptWeb(){
  return "你是一位严谨的错题分析老师。只输出一个 JSON 对象，不要输出解释文字或 Markdown 代码块。"
    + "JSON 字段：{\"errorType\":\"concept_misunderstanding|knowledge_gap|careless|calculation_error|memory_error|question_misread|reasoning_error|unknown\","
    + "\"knowledgePoint\":\"考察知识点\",\"reason\":\"错因分析\",\"correctExplanation\":\"正确思路\","
    + "\"memoryTip\":\"记忆技巧\",\"suggestedActions\":[\"review|practice_similar|add_collection|re_learn\"]}。"
    + "不要修改或质疑标准答案，只分析用户为什么做错；每个字段用简洁中文，reason 不超过 300 字。";
}
function analysisUserPromptWeb(q, userAnswer, correctAnswer, historySummary, kpNames){
  const lines = [];
  lines.push("【题型】" + typeName(q.type || "single"));
  lines.push("【题干】" + stripMarkup(q.question || ""));
  if((q.options || []).length) lines.push("【选项】" + q.options.map((o, i) => String.fromCharCode(65 + i) + ". " + stripMarkup(o)).join(" / "));
  lines.push("【标准答案】" + (correctAnswer || displayAnswer(q)));
  lines.push("【题目解析】" + stripMarkup(q.explanation || ""));
  lines.push("【用户作答】" + (Array.isArray(userAnswer) ? userAnswer.join("") : String(userAnswer === undefined || userAnswer === null ? "" : userAnswer)));
  if(historySummary) lines.push("【历史作答摘要】" + historySummary);
  if(kpNames && kpNames.length) lines.push("【已知知识点】" + kpNames.join("、"));
  return lines.join("\n");
}
function parseAnalysisResponseWeb(raw){
  const text = String(raw || "").trim();
  const a = text.indexOf("{"); const b = text.lastIndexOf("}");
  if(a < 0 || b <= a) return null;
  let obj;
  try{ obj = JSON.parse(text.slice(a, b + 1)); }catch(e){ return null; }
  const body = (obj && obj.analysis && typeof obj.analysis === "object") ? obj.analysis : obj;
  const rawType = body.errorType || body.error_type || "unknown";
  const clean = (s, max) => { let t = (s === undefined || s === null) ? "" : String(s); if(t.length > max) t = t.slice(0, max); return t; };
  const reason = clean(body.reason, 1200), expl = clean(body.correctExplanation || body.correct_explanation, 1500), tip = clean(body.memoryTip || body.memory_tip, 400);
  if(!reason && !expl && !tip) return null;
  const actions = [];
  const rawArr = body.suggestedActions || body.suggested_actions || [];
  if(Array.isArray(rawArr)) rawArr.forEach(x => { const s = String(x).trim(); if(["review","practice_similar","add_collection","re_learn"].includes(s) && !actions.includes(s)) actions.push(s); });
  return { errorType:analysisNormalizeTypeWeb(rawType), knowledgePoint:clean(body.knowledgePoint || body.knowledge_point, 80), reason, correctExplanation:expl, memoryTip:tip, suggestedActions:actions };
}
async function analyzeWrongWeb(questionRef, question, userAnswer, attemptId, force){
  const ref = resolveRefWeb(questionRef);
  let q = question; const hit = refQuestionWeb(ref); if(hit && (!q || true)) q = hit.question;
  if(!q) throw new Error("题目已不存在");
  if(!force){ const cached = findAnalysisWeb(ref, q, userAnswer); if(cached) return cached; }
  const key = await vaultGetSecret("aiKey"); if(!key) throw new Error("请先在设置「密钥与保险库」保存 API Key");
  const model = String(cfg("ai.model") || "").trim(); if(!model) throw new Error("请先在设置选择模型");
  let historySummary = "";
  if(cfg("ai.shareHistory") === true){
    const total = (DB.records || []).reduce((n, r) => n + (r.items || []).length, 0);
    const w = (DB.wrong || []).find(x => resolveRefWeb(qref(x.paperId || "", (x.question && x.question.id) || "")) === ref);
    historySummary = "累计作答 " + total + " 题；" + (w ? ("错 " + (w.wrongCount || 1) + " 次") : "错题集暂无记录");
  }
  const kpNames = kpPointsForRefWeb(ref).map(k => k.name);
  const ua = Array.isArray(userAnswer) ? userAnswer.join("") : String(userAnswer === undefined || userAnswer === null ? "" : userAnswer);
  const correct = displayAnswer(q);
  const reply = await aiChatOnce([{ role:"system", content:analysisSystemPromptWeb() }, { role:"user", content:analysisUserPromptWeb(q, ua, correct, historySummary, kpNames) }]);
  if(!String(reply || "").trim()) throw new Error("AI 没有返回分析内容");
  const body = parseAnalysisResponseWeb(reply); if(!body) throw new Error("AI 返回的分析不是有效 JSON，请重试");
  const t = isoNow();
  const a = { id:"analysis-" + uid("an"), questionRef:ref, attemptId:attemptId || "", userAnswer:ua, correctAnswer:correct, analysis:body,
    model:model, promptVersion:1, questionHash:questionHashWeb(q), questionSnapshot:clone(q), createdAt:t, updatedAt:t, userCorrectedType:"" };
  DB.aiAnalyses = (DB.aiAnalyses || []).filter(x => analysisCacheKeyWeb(x.questionRef, x.questionSnapshot || q, x.userAnswer) !== analysisCacheKeyWeb(ref, q, ua));
  DB.aiAnalyses.push(a);
  if(DB.aiAnalyses.length > 500) DB.aiAnalyses.splice(0, DB.aiAnalyses.length - 500);
  saveDB(true);
  return a;
}
function analysisQuestionChangedWeb(a){
  if(!a || !a.questionSnapshot) return false;
  const hit = refQuestionWeb(a.questionRef);
  if(!hit) return true;
  return questionHashWeb(hit.question) !== questionHashWeb(a.questionSnapshot);
}
/* ---------- 通知 / PWA / 多标签 / 快捷键 ---------- */
function notificationBodyWeb(rule, snap, now){
  let title = rule.title || ""; let body = rule.body || "";
  if(rule.type === "daily_study"){ if(!title) title = "今天还有学习任务"; body = "今日目标 " + snap.target + " 题，已完成 " + Math.max(snap.record.uniqueQuestionCount || 0, snap.record.reviewedCount || 0) + " 题"; }
  else if(rule.type === "due_review"){ if(!title) title = "有到期复习"; body = (snap.dueRefs || []).length ? ("有 " + snap.dueRefs.length + " 道题到期复习") : "今天没有到期复习，可以提前做几道新题"; }
  else if(rule.type === "exam_countdown"){
    if(!title) title = "考试倒计时";
    if(!snap.examPlanName && (snap.examDaysLeft === null || snap.examDaysLeft === undefined)) return null;
    const nm = snap.examPlanName || "考试";
    if(snap.examDaysLeft !== null && snap.examDaysLeft !== undefined) body = snap.examDaysLeft > 0 ? (nm + " 还有 " + snap.examDaysLeft + " 天") : (snap.examDaysLeft === 0 ? (nm + " 今天开考") : (nm + " 已结束"));
    else body = nm;
  } else if(rule.type === "plan_incomplete"){
    if(!title) title = "今日计划未完成";
    const done = Math.max(snap.record.uniqueQuestionCount || 0, snap.record.reviewedCount || 0);
    if(done >= snap.target) return null;
    body = "今日还有 " + Math.max(0, snap.target - done) + " 道任务未完成";
  } else if(!title) title = "智阅题库";
  return { title, body };
}
function firedNotificationsWeb(){
  try{ return JSON.parse(localStorage.getItem("zhiyue_notify_fired_v1") || "{}") || {}; }catch(e){ return {}; }
}
function saveFiredNotificationsWeb(obj){ try{ localStorage.setItem("zhiyue_notify_fired_v1", JSON.stringify(obj)); }catch(e){} }
async function checkNotificationsWeb(){
  if(!DB || !DB.notifications) return;
  const prefs = DB.notifications; const now = Date.now(); const d = new Date(now);
  const wd = isoWeekday(now); const today = localDayKey(now);
  const fired = firedNotificationsWeb(); let changedFired = false;
  for(const rule of (prefs.rules || [])){
    if(!rule || !rule.enabled) continue;
    if(!(rule.weekdays || []).includes(wd)) continue;
    if(d.getHours() !== (+rule.hour || 0) || d.getMinutes() !== (+rule.minute || 0)) continue;
    const k = today + "|" + rule.id;
    if(fired[k]) continue;
    fired[k] = now; changedFired = true;
    const snap = dailySnapshotWeb(now);
    const content = notificationBodyWeb(rule, snap, now); if(!content) continue;
    toast(content.title + "：" + content.body, "warn", 9000);
    try{
      if(typeof Notification !== "undefined" && Notification.permission === "granted"){
        const n = new Notification(content.title, { body:content.body, tag:"zhiyue-" + rule.id });
        setTimeout(() => { try{ n.close(); }catch(e){} }, 12000);
      }
    }catch(e){}
  }
  if(changedFired){
    const keys = Object.keys(fired); if(keys.length > 120) keys.sort().slice(0, keys.length - 80).forEach(k => delete fired[k]);
    saveFiredNotificationsWeb(fired);
  }
}
function scheduleNotificationsWeb(){
  if(NOTIFY_TIMER) clearInterval(NOTIFY_TIMER);
  NOTIFY_TIMER = setInterval(() => { checkNotificationsWeb(); }, 30000);
  setTimeout(() => { checkNotificationsWeb(); }, 4000);
}
async function notificationPermissionWeb(){ return (typeof Notification !== "undefined") ? Notification.permission : "unsupported"; }
async function requestNotificationPermissionWeb(){
  if(typeof Notification === "undefined") return "unsupported";
  try{ return await Notification.requestPermission(); }catch(e){ return "denied"; }
}
function injectManifestWeb(){
  try{
    let link = document.querySelector('link[rel="manifest"]');
    if(!link){ link = document.createElement("link"); link.rel = "manifest"; document.head.appendChild(link); }
    const icon = "data:image/svg+xml," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128"><rect width="128" height="128" rx="28" fill="#3b5bdb"/><text x="64" y="82" text-anchor="middle" font-size="64" fill="#fff" font-family="sans-serif">题</text></svg>');
    const manifest = { name:"智阅题库", short_name:"智阅题库", start_url:location.href.split("#")[0], scope:location.href.split("#")[0].replace(/[^/]*$/, ""),
      display:"standalone", background_color:"#f5f6fb", theme_color:"#3b5bdb", icons:[{ src:icon, sizes:"any", type:"image/svg+xml", purpose:"any" }] };
    link.href = "data:application/manifest+json," + encodeURIComponent(JSON.stringify(manifest));
    let meta = document.querySelector('meta[name="theme-color"]');
    if(!meta){ meta = document.createElement("meta"); meta.name = "theme-color"; meta.content = "#3b5bdb"; document.head.appendChild(meta); }
  }catch(e){}
}
let INSTALL_PROMPT = null;
window.addEventListener("beforeinstallprompt", e => { e.preventDefault(); INSTALL_PROMPT = e; });

/* ---------- 多标签页同步（BroadcastChannel + storage） ---------- */
function broadcastDBChange(meta){
  try{ if(TAB_CHANNEL) TAB_CHANNEL.postMessage({ type:"db", version:meta.version, writerId:TAB_ID, ts:meta.ts }); }catch(e){}
}
function syncNewerRemoteBeforeLocalChangeWeb(){
  try{
    const raw = store.get(KEY.db); if(!raw) return false;
    const remote = JSON.parse(raw);
    const rv = (remote && remote._meta && +remote._meta.version) || 0;
    const lv = (DB && DB._meta && +DB._meta.version) || 0;
    if(rv <= lv) return false;
    loadDB();
    PENDING_REMOTE_DB = false;
    return true;
  }catch(e){ return false; }
}
function mergeRemoteIntoLocalDBWeb(remote){
  if(!remote || typeof remote !== "object" || !DB) return;
  if(!Array.isArray(DB.papers)) DB.papers = [];
  if(!Array.isArray(DB.wrong)) DB.wrong = [];
  if(!Array.isArray(DB.records)) DB.records = [];
  if(!DB.chats || typeof DB.chats !== "object") DB.chats = {};
  if(!DB.study) DB.study = defaultStudy();
  if(!DB.study.userQuestionStates || typeof DB.study.userQuestionStates !== "object") DB.study.userQuestionStates = {};
  if(!Array.isArray(DB.study.collections)) DB.study.collections = [];
  if(!DB.study.collectionItems || typeof DB.study.collectionItems !== "object") DB.study.collectionItems = {};
  if(!DB.study.reviewStates || typeof DB.study.reviewStates !== "object") DB.study.reviewStates = {};
  if(!Array.isArray(DB.study.reviewEvents)) DB.study.reviewEvents = [];
  if(!DB.study.dailyPlan) DB.study.dailyPlan = defaultDailyPlan();
  if(!DB.study.dailyRecords || typeof DB.study.dailyRecords !== "object") DB.study.dailyRecords = {};
  // 试卷：按 id 合并，同 id 取较新的更新时间
  (Array.isArray(remote.papers) ? remote.papers : []).forEach(rp => {
    if(!rp || !rp.id) return;
    const i = DB.papers.findIndex(p => p && p.id === rp.id);
    if(i < 0){ DB.papers.push(rp); return; }
    const lu = Date.parse(DB.papers[i].updatedAt) || 0, ru = Date.parse(rp.updatedAt) || 0;
    if(ru > lu) DB.papers[i] = rp;
  });
  // 错题：按 id / key 合并，错误次数取大，其余取较新
  (Array.isArray(remote.wrong) ? remote.wrong : []).forEach(rw => {
    if(!rw) return;
    const i = DB.wrong.findIndex(w => w && (w.id === rw.id || (w.key && rw.key && w.key === rw.key)));
    if(i < 0){ DB.wrong.push(rw); return; }
    const l = DB.wrong[i];
    const lu = Date.parse(l.updatedAt || l.lastAt || "") || 0, ru = Date.parse(rw.updatedAt || rw.lastAt || "") || 0;
    const wc = Math.max(+l.wrongCount || 1, +rw.wrongCount || 1);
    if(ru > lu) DB.wrong[i] = Object.assign({}, rw, { wrongCount: wc });
    else if(wc > (+l.wrongCount || 1)) l.wrongCount = wc;
  });
  // 记录：按 id 去重追加并保持最多 60 条
  const recIds = new Set(DB.records.map(r => r && r.id));
  let recAdded = false;
  (Array.isArray(remote.records) ? remote.records : []).forEach(r => {
    if(r && r.id && !recIds.has(r.id)){ DB.records.push(r); recIds.add(r.id); recAdded = true; }
  });
  if(recAdded){
    DB.records.sort((a,b) => (Date.parse(b.endTime || b.endAt) || 0) - (Date.parse(a.endTime || a.endAt) || 0));
    if(DB.records.length > 60) DB.records = DB.records.slice(0, 60);
  }
  Object.keys(remote.chats || {}).forEach(k => {
    const r = remote.chats[k]; if(!r) return;
    const l = DB.chats[k];
    if(!l || (Date.parse(r.updatedAt) || 0) > (Date.parse(l.updatedAt) || 0)) DB.chats[k] = r;
  });
  // 学习数据：复用云同步的合并策略
  const rs = remote.study || {};
  const states = Array.isArray(rs.userQuestionStates) ? rs.userQuestionStates : Object.values(rs.userQuestionStates || {});
  states.forEach(r => {
    if(!r) return;
    const key = r.id || ((r.paperId || "") + ":" + (r.questionId || "")); if(!key) return;
    DB.study.userQuestionStates[key] = studyMergeState(DB.study.userQuestionStates[key], r);
  });
  if(Array.isArray(rs.collections)){
    const m = studyMergeCollections(DB.study.collections, rs.collections);
    if(m.changed) DB.study.collections = m.list;
  }
  if(Array.isArray(rs.collectionItems)){
    const m = studyMergeItems(DB.study.collectionItems, rs.collectionItems);
    if(m.changed) DB.study.collectionItems = m.items;
  }
  const rStates = Array.isArray(rs.reviewStates) ? rs.reviewStates : Object.values(rs.reviewStates || {});
  if(rStates.length || (rs.reviewEvents || []).length){
    const m = studyMergeReview(DB.study.reviewStates, DB.study.reviewEvents, rStates, rs.reviewEvents || []);
    if(m.changed){ DB.study.reviewStates = m.states; DB.study.reviewEvents = m.events; }
  }
  if(rs.dailyPlan){
    const p = studyMergePlan(DB.study.dailyPlan, rs.dailyPlan);
    if(JSON.stringify(p) !== JSON.stringify(DB.study.dailyPlan)) DB.study.dailyPlan = p;
  }
  const rDaily = Array.isArray(rs.dailyRecords) ? rs.dailyRecords : Object.values(rs.dailyRecords || {});
  rDaily.forEach(r => {
    if(!r || !r.date) return;
    DB.study.dailyRecords[r.date] = studyMergeDaily(DB.study.dailyRecords[r.date], r);
  });
  // 1.6.0 扩展数据
  if(remote.questionMerges){
    const m = v16MergeMergesWeb(DB.questionMerges || {}, Object.values(remote.questionMerges));
    if(m.changed) DB.questionMerges = m.map;
  }
  if(remote.knowledge){
    const m = v16MergeKnowledgeWeb(DB.knowledge || { points:[], links:{} }, remote.knowledge);
    if(m.changed) DB.knowledge = m.data;
  }
  if(Array.isArray(remote.aiAnalyses)){
    const m = v16MergeAnalysesWeb(DB.aiAnalyses || [], remote.aiAnalyses);
    if(m.changed) DB.aiAnalyses = m.items;
  }
  if(remote.examPlans){
    const m = v16MergeExamPlansWeb(DB.examPlans || { plans:[], activePlanId:"" }, remote.examPlans);
    if(m.changed) DB.examPlans = m.data;
  }
  if(remote.assets){
    const m = v16MergeAssetsWeb(DB.assets || { items:[] }, remote.assets);
    if(m.changed) DB.assets = m.index;
  }
  if(remote.notifications && (Date.parse(remote.notifications.updatedAt) || 0) > (Date.parse((DB.notifications || {}).updatedAt) || 0)){
    DB.notifications = remote.notifications;
  }
  if(!DB.importTemplates || typeof DB.importTemplates !== "object") DB.importTemplates = {};
  Object.keys(remote.importTemplates || {}).forEach(k => { if(!(k in DB.importTemplates)) DB.importTemplates[k] = remote.importTemplates[k]; });
  if(remote.stats && typeof remote.stats === "object"){
    DB.stats = DB.stats || {};
    DB.stats.totalAttempts = Math.max(+DB.stats.totalAttempts || 0, +remote.stats.totalAttempts || 0);
    DB.stats.totalAnswered = Math.max(+DB.stats.totalAnswered || 0, +remote.stats.totalAnswered || 0);
  }
}
function handleRemoteDBUpdateWeb(){
  try{
    const raw = store.get(KEY.db); if(!raw) return;
    const remote = JSON.parse(raw);
    const rv = (remote._meta && +remote._meta.version) || 0;
    const lv = (DB && DB._meta && +DB._meta.version) || 0;
    if(rv <= lv) return;
    if(typeof Quiz !== "undefined" && Quiz.active && Quiz.s && !Quiz.s.submitted){
      PENDING_REMOTE_DB = true;
      toast("其他标签页已更新题库；交卷后将自动同步","warn",5200);
      return;
    }
    loadDB();
    if(typeof render === "function") render();
    toast("已同步其他标签页的数据更新","ok",2400);
  }catch(e){}
}
function setupMultiTabWeb(){
  try{
    if(typeof BroadcastChannel !== "undefined"){
      TAB_CHANNEL = new BroadcastChannel("zhiyue-tiku-sync");
      TAB_CHANNEL.onmessage = ev => { const d = ev.data; if(d && d.type === "db" && d.writerId !== TAB_ID) handleRemoteDBUpdateWeb(); };
    }
  }catch(e){}
  window.addEventListener("storage", ev => { if(ev && ev.key === KEY.db) handleRemoteDBUpdateWeb(); });
  window.addEventListener("focus", () => { if(PENDING_REMOTE_DB && (!Quiz.active || !Quiz.s || Quiz.s.submitted)){ PENDING_REMOTE_DB = false; handleRemoteDBUpdateWeb(); } });
}

/* ---------- 键盘快捷键 ---------- */
let QUIZ_KB_FOCUS = 0;
let QUIZ_KB_KEY = "";
function isEditableTargetWeb(el){
  if(!el) return false;
  const tag = (el.tagName || "").toUpperCase();
  return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || el.isContentEditable === true;
}
function closeTopModalWeb(){
  const root = document.getElementById("modal-root");
  if(root && root.innerHTML.trim()){
    const btn = root.querySelector("[data-close]");
    if(btn){ btn.click(); return true; }
    return true;
  }
  const dm = document.getElementById("drawer-mask");
  if(dm && getComputedStyle(dm).display !== "none"){ dm.click(); return true; }
  return false;
}
function setupShortcutsWeb(){
  window.addEventListener("keydown", ev => {
    if(ev.key === "Escape"){
      if(closeTopModalWeb()){ ev.preventDefault(); return; }
      if(typeof Quiz !== "undefined" && Quiz.active && Quiz.s && !Quiz.s.submitted){
        const ex = document.getElementById("q-exit"); if(ex){ ev.preventDefault(); ex.click(); }
      }
      return;
    }
    if(isEditableTargetWeb(ev.target)) return;
    const mod = ev.metaKey || ev.ctrlKey;
    const key = String(ev.key || "").toLowerCase();
    if(typeof Quiz !== "undefined" && Quiz.active && Quiz.s && !Quiz.s.submitted && !mod){
      const q = Quiz.s.questions[Quiz.s.idx];
      const opts = Array.from(document.querySelectorAll("#q-main .opt:not(.dis)"));
      if(opts.length && q && (q.type === "single" || q.type === "multi" || q.type === "judge")){
        const qkey = String(q.id) + "#" + Quiz.s.idx;
        if(QUIZ_KB_KEY !== qkey){ QUIZ_KB_KEY = qkey; QUIZ_KB_FOCUS = 0; }
        if(ev.key === "ArrowDown" || ev.key === "ArrowUp"){
          ev.preventDefault();
          const n = opts.length; QUIZ_KB_FOCUS = ev.key === "ArrowDown" ? (QUIZ_KB_FOCUS + 1) % n : (QUIZ_KB_FOCUS - 1 + n) % n;
          opts.forEach(o => o.classList.remove("kbfocus")); opts[QUIZ_KB_FOCUS].classList.add("kbfocus"); opts[QUIZ_KB_FOCUS].scrollIntoView({ block:"nearest" });
          return;
        }
        if(ev.key === " " || ev.code === "Space"){
          ev.preventDefault();
          if(QUIZ_KB_FOCUS < 0 || QUIZ_KB_FOCUS >= opts.length) QUIZ_KB_FOCUS = 0;
          opts.forEach(o => o.classList.remove("kbfocus")); opts[QUIZ_KB_FOCUS].classList.add("kbfocus");
          opts[QUIZ_KB_FOCUS].click();
          return;
        }
      }
    }
    if(mod){
      if(key === "f"){ ev.preventDefault(); if(route() === "search"){ const i = document.querySelector("#sq-kw"); if(i) i.focus(); } else { go("search"); setTimeout(() => { const i = document.querySelector("#sq-kw"); if(i) i.focus(); }, 120); } return; }
      if(key === "n"){ ev.preventDefault(); go("smart"); return; }
      if(ev.key === "Enter"){
        if(typeof Quiz !== "undefined" && Quiz.active && Quiz.s && !Quiz.s.submitted){ ev.preventDefault(); Quiz.submit({}); }
        return;
      }
      if(ev.key === "ArrowLeft" || ev.key === "ArrowRight"){
        if(typeof Quiz !== "undefined" && Quiz.active && Quiz.s && !Quiz.s.submitted){
          ev.preventDefault();
          const nextIdx = Quiz.s.idx + (ev.key === "ArrowRight" ? 1 : -1);
          if(nextIdx >= 0 && nextIdx < Quiz.s.questions.length) Quiz.goto(nextIdx);
        }
        return;
      }
      if(key === "1"){ ev.preventDefault(); go("home"); return; }
      if(key === "2"){ ev.preventDefault(); go("search"); return; }
      if(key === "3"){ ev.preventDefault(); go("wrong"); return; }
      if(key === "4"){ ev.preventDefault(); go("report"); return; }
    }
  });
}

/* ---------- 初始化 1.6.0 ---------- */
async function initV16(){
  try{ await loadAssetsToMemWeb(); }catch(e){}
  try{ normalizeV16Web(); }catch(e){}
  try{ migrateLegacyAssetsWeb(); }catch(e){}
  try{ setupMultiTabWeb(); }catch(e){}
  try{ setupShortcutsWeb(); }catch(e){}
  try{ scheduleNotificationsWeb(); }catch(e){}
  try{ injectManifestWeb(); }catch(e){}
  try{ await maybeAutoBackupWeb(); }catch(e){}
}
/* ---------- 路由：智能组卷 ---------- */
let SMART_UI = null;
function smartUIInitWeb(params){
  params = params || {};
  const preset = params.preset || "balanced";
  const base = smartPresetWeb(preset);
  SMART_UI = Object.assign(base, {
    totalQuestions: 20, totalScore: 0, duration: 30,
    typeQuotas:{}, knowledgeWeights:{}, collectionId: params.collectionId || "", customDifficulty:false, _originKey: JSON.stringify(params || {})
  });
  if(params.collectionId){ SMART_UI.sources = ["collection"]; SMART_UI.preset = "custom"; }
  if(params.source){ SMART_UI.sources = [params.source]; if(params.source === "collection" && params.collectionId) SMART_UI.collectionId = params.collectionId; SMART_UI.preset = "custom"; }
}
ROUTES.smart = function(params){
  const $ = s => $view.querySelector(s);
  const originKey = JSON.stringify(params || {});
  if(!SMART_UI || SMART_UI._originKey !== originKey) smartUIInitWeb(params);
  const st = SMART_UI;
  const presets = [["balanced","均衡"],["weak","薄弱"],["exam","模拟"],["random","随机"],["custom","自定义"]];
  const sources = [["bank","题库"],["wrong","错题"],["favorite","收藏"],["review","复习"],["collection","专题"]];
  const kps = activeKpsWeb();
  const colls = activeCollections();
  const pct = v => Math.round((+v || 0) * 100);
  $view.innerHTML =
    '<div class="hero"><h2>智能组卷</h2><p>按可解释规则评分（错题 35% · 难度 25% · 复习 20% · 知识点 10% · 时间 10%），按题型与难度配额抽取；相同随机种子结果可复现，不重复抽题。</p></div>' +
    '<div class="card"><div class="label">组卷模式</div><div class="row" style="gap:.4rem;flex-wrap:wrap;margin:.4rem 0">' +
      presets.map(([k,l]) => '<button class="chip ' + (st.preset === k ? "on" : "") + '" data-smpreset="' + k + '">' + l + '</button>').join("") + '</div>' +
      '<div class="hint">均衡：题型与难度均匀；薄弱：只从错题/全部题库并提高低正确率题；模拟：接近考试难度分布；随机：按条件随机抽题。</div></div>' +
    '<div class="card"><div class="label">题目来源（可多选）</div><div class="row" style="gap:.4rem;flex-wrap:wrap;margin:.4rem 0">' +
      sources.map(([k,l]) => '<button class="chip ' + (st.sources.includes(k) ? "on" : "") + '" data-smsrc="' + k + '">' + l + '</button>').join("") + '</div>' +
      (st.sources.includes("collection") ? '<div class="field" style="margin-top:.5rem"><label class="label" for="sm-coll">选择专题</label><select class="input" id="sm-coll"><option value="">全部 / 有专题的题</option>' +
        colls.map(c => '<option value="' + esc(c.id) + '"' + (st.collectionId === c.id ? " selected" : "") + '>' + esc(c.name) + '</option>').join("") + '</select></div>' : "") +
    '</div>' +
    '<div class="grid g2"><div class="card"><div class="label">题量与分值</div>' +
      '<div class="field"><label class="label" for="sm-total">题目数量</label><input class="input" type="number" id="sm-total" min="1" max="100" value="' + st.totalQuestions + '"></div>' +
      '<div class="field"><label class="label" for="sm-score">目标总分（0 = 原分值）</label><input class="input" type="number" id="sm-score" min="0" max="300" step="5" value="' + st.totalScore + '"></div>' +
      '<div class="field"><label class="label" for="sm-dur">建议时长（分钟）</label><input class="input" type="number" id="sm-dur" min="5" max="240" step="5" value="' + st.duration + '"></div>' +
      '<div class="field"><label class="label" for="sm-mode">模式</label><select class="input" id="sm-mode"><option value="practice"' + (st.mode === "practice" ? " selected" : "") + '>练习</option><option value="exam"' + (st.mode === "exam" ? " selected" : "") + '>考试</option></select></div>' +
    '</div><div class="card"><div class="label">难度分布（自动归一）</div>' +
      [["easy","简单"],["medium","中等"],["hard","困难"]].map(([k,l]) =>
        '<div class="field"><label class="label" for="sm-d-' + k + '">' + l + ' %</label><input class="input" type="number" id="sm-d-' + k + '" min="0" max="100" step="5" value="' + pct(st.difficulty[k]) + '"></div>').join("") +
      '<label class="row" style="gap:.5rem;margin-top:.5rem;cursor:pointer"><input type="checkbox" id="sm-avoid"' + (st.avoidRecentlyCorrect ? " checked" : "") + '> 避开最近 7 天答对的题</label>' +
    '</div></div>' +
    '<div class="card"><div class="label">题型配额（0 = 不限）</div><div class="grid g2">' +
      TYPE_ORDER.map(t => '<div class="field"><label class="label" for="sm-tq-' + t + '">' + typeName(t) + ' %</label><input class="input" type="number" id="sm-tq-' + t + '" min="0" max="100" step="5" value="' + pct(st.typeQuotas[t] || 0) + '"></div>').join("") +
    '</div></div>' +
    (kps.length ? '<div class="card"><div class="label">知识点权重（0 = 不侧重）</div><div class="grid g2">' +
      kps.map(k => '<div class="field"><label class="label" for="sm-kw-' + esc(k.id) + '">' + esc(k.name) + '</label><input class="input" type="number" data-smkw="' + esc(k.id) + '" id="sm-kw-' + esc(k.id) + '" min="0" max="5" step="1" value="' + (+st.knowledgeWeights[k.id] || 0) + '"></div>').join("") + '</div></div>' : "") +
    '<div class="card"><div class="field"><label class="label" for="sm-seed">随机种子（留空自动生成；相同种子结果可复现）</label><input class="input" id="sm-seed" placeholder="留空随机" value="' + esc(st.seed || "") + '"></div>' +
      '<div class="row" style="margin-top:.75rem"><span class="hint grow">按策略从候选题抽取，不重复、不修改原题库</span><button class="btn p" id="sm-go">▶ 生成并开始</button></div></div>';
  const rerender = () => ROUTES.smart(Object.assign({}, params));
  $view.querySelectorAll("[data-smpreset]").forEach(b => b.onclick = () => {
    const name = b.dataset.smpreset;
    if(name === "custom"){ SMART_UI.preset = "custom"; rovrerRerenderSmart(); return; }
    const base = smartPresetWeb(name);
    SMART_UI = Object.assign(SMART_UI, base, { collectionId:SMART_UI.collectionId });
    if(name === "exam") SMART_UI.mode = "exam"; else SMART_UI.mode = "practice";
    rovrerRerenderSmart();
  });
  $view.querySelectorAll("[data-smsrc]").forEach(b => b.onclick = () => {
    const k = b.dataset.smsrc;
    if(SMART_UI.sources.includes(k)){ if(SMART_UI.sources.length > 1) SMART_UI.sources = SMART_UI.sources.filter(x => x !== k); }
    else SMART_UI.sources = SMART_UI.sources.concat([k]);
    SMART_UI.preset = "custom"; rovrerRerenderSmart();
  });
  const collSel = $("#sm-coll"); if(collSel) collSel.onchange = () => { SMART_UI.collectionId = collSel.value; };
  const bindNum = (sel, fn) => { const el = $(sel); if(el) el.onchange = () => fn(+el.value || 0); };
  bindNum("#sm-total", v => SMART_UI.totalQuestions = Math.max(1, v));
  bindNum("#sm-score", v => SMART_UI.totalScore = Math.max(0, v));
  bindNum("#sm-dur", v => SMART_UI.duration = Math.max(5, v));
  const modeSel = $("#sm-mode"); if(modeSel) modeSel.onchange = () => SMART_UI.mode = modeSel.value;
  ["easy","medium","hard"].forEach(k => bindNum("#sm-d-" + k, v => SMART_UI.difficulty[k] = Math.max(0, v) / 100));
  TYPE_ORDER.forEach(t => bindNum("#sm-tq-" + t, v => { if(v <= 0) delete SMART_UI.typeQuotas[t]; else SMART_UI.typeQuotas[t] = Math.max(0, v) / 100; }));
  $view.querySelectorAll("[data-smkw]").forEach(el => el.onchange = () => {
    const v = +el.value || 0; if(v <= 0) delete SMART_UI.knowledgeWeights[el.dataset.smkw]; else SMART_UI.knowledgeWeights[el.dataset.smkw] = v;
  });
  const avoid = $("#sm-avoid"); if(avoid) avoid.onchange = () => SMART_UI.avoidRecentlyCorrect = avoid.checked;
  const seed = $("#sm-seed"); if(seed) seed.oninput = () => SMART_UI.seed = seed.value.trim();
  $("#sm-go").onclick = () => {
    const strategy = {
      preset:SMART_UI.preset, totalQuestions:SMART_UI.totalQuestions, totalScore:SMART_UI.totalScore, duration:SMART_UI.duration, mode:SMART_UI.mode,
      difficulty:SMART_UI.difficulty, typeQuotas:SMART_UI.typeQuotas, knowledgeWeights:SMART_UI.knowledgeWeights,
      sources:SMART_UI.sources.slice(), collectionId:SMART_UI.collectionId, avoidRecentlyCorrect:SMART_UI.avoidRecentlyCorrect, seed:SMART_UI.seed || ""
    };
    const built = smartBuildWeb(strategy, { filter:{} });
    if(!built){ toast("当前条件下没有可用题目，请放宽来源或筛选","warn"); return; }
    SMART_UI.seed = built.strategy.seed;
    toast("已生成 " + built.snapshot.selectedCount + " 题（候选 " + built.snapshot.candidateCount + " 题）","ok");
    startQuiz({ paper:built.paper, questions:built.paper.questions, mode:built.mode,
      durationSec: built.mode === "exam" ? built.strategy.duration * 60 : 0,
      shuffleOptions:cfg(built.mode === "exam" ? "exam.shuffleOptions" : "practice.shuffleOptions"),
      layout:cfg(built.mode === "exam" ? "exam.layout" : "practice.layout") || (built.mode === "exam" ? "single" : "all"),
      title:built.paper.title, source:built.source });
  };
  function rovrerRerenderSmart(){ ROUTES.smart(Object.assign({}, params)) }
};

/* ---------- 路由：文档导入 ---------- */
let DOC_UI = null;
function docResetWeb(){ DOC_UI = { fileName:"", bytes:null, format:"", sheets:[], drafts:[], warnings:[], pendingImages:[], mapping:{}, sheetIndex:0, headerRow:0, title:"", subject:"", error:"", message:"", busy:false }; }
async function docParseFileWeb(){
  const st = DOC_UI; st.busy = true; st.error = ""; st.message = ""; st.drafts = []; st.warnings = []; st.sheets = [];
  try{
    const ext = (st.fileName.split(".").pop() || "").toLowerCase();
    let result;
    if(ext === "pdf") result = await parsePdfBytesWeb(st.bytes, st.fileName);
    else if(ext === "docx") result = await parseDocxBytesWeb(st.bytes, st.fileName);
    else if(ext === "xlsx"){
      const parsed = await parseXlsxBytesWeb(st.bytes);
      if(parsed.error){ result = { format:"XLSX", drafts:[], warnings:[], error:parsed.error }; }
      else {
        st.sheets = parsed.sheets; st.sheetIndex = 0; st.headerRow = 0;
        const first = parsed.sheets[0];
        st.mapping = xlsxDefaultMappingWeb(first ? (first.rows[0] || []) : []);
        const dres = xlsxDraftsWeb(first, 0, st.mapping, st.fileName);
        result = { format:"XLSX", drafts:dres.drafts, warnings:dres.warnings, error:dres.drafts.length ? null : (dres.warnings[0] || "没有解析出题目") };
      }
    } else result = { format:"", drafts:[], warnings:[], error:"仅支持 .pdf / .docx / .xlsx 文档" };
    st.format = result.format || ""; st.warnings = result.warnings || []; st.pendingImages = result.pendingImages || [];
    st.drafts = finalizeDraftImagesWeb(result);
    st.error = result.error || ""; if(st.error) st.message = st.error;
  }catch(e){ st.error = "解析失败：" + (e && e.message ? e.message : e); }
  st.busy = false;
  ROUTES.importdoc({});
}
function docReparseXlsxWeb(){
  const st = DOC_UI; if(st.format !== "XLSX" || !st.sheets.length) return;
  const sheet = st.sheets[st.sheetIndex] || st.sheets[0];
  const d = xlsxDraftsWeb(sheet, st.headerRow, st.mapping, st.fileName);
  st.drafts = d.drafts; st.warnings = d.warnings; st.error = st.drafts.length ? "" : (d.warnings[0] || "没有解析出题目");
  ROUTES.importdoc({});
}
const DOC_FIELDS = [["question","题目"],["type","题型"],["options","选项（合并列）"],["optionA","选项 A"],["optionB","选项 B"],["optionC","选项 C"],["optionD","选项 D"],["answer","答案"],["explanation","解析"],["tags","标签/知识点"],["score","分值"]];
ROUTES.importdoc = function(){
  const $ = s => $view.querySelector(s);
  if(!DOC_UI) docResetWeb();
  const st = DOC_UI;
  const sheet = st.sheets[st.sheetIndex];
  const headerRowData = sheet && sheet.rows && sheet.rows[st.headerRow] ? sheet.rows[st.headerRow] : [];
  const headers = headerRowData.map(x => String(x || "").trim());
  const templates = Object.keys(DB.importTemplates || {}).sort();
  let html = '<div class="hero"><h2>文档导入</h2><p>支持 PDF / Word(.docx) / Excel(.xlsx)。端内解析，不上传文档；解析结果先进入草稿，校对确认后才写入题库。PDF 为文字型基础提取，扫描件请用 iOS 端 OCR 或粘贴文本导入。</p></div>' +
    '<div class="card"><div class="row"><input type="file" id="doc-file" accept=".pdf,.docx,.xlsx" style="flex:1">' +
      (st.fileName ? '<span class="badge gray">' + esc(st.fileName) + '</span>' : "") + '</div>' +
      (st.busy ? '<div class="hint" style="margin-top:.5rem">正在解析文档…</div>' : "") +
      (st.message ? '<div class="hint" style="margin-top:.5rem">' + esc(st.message) + '</div>' : "") +
    '</div>';
  if(st.format === "XLSX" && st.sheets.length){
    html += '<div class="card"><div class="label">工作表与表头映射</div>' +
      (st.sheets.length > 1 ? '<div class="field"><label class="label" for="doc-sheet">工作表</label><select class="input" id="doc-sheet">' + st.sheets.map((s, i) => '<option value="' + i + '"' + (i === st.sheetIndex ? " selected" : "") + '>' + esc(s.name) + '</option>').join("") + '</select></div>' : "") +
      '<div class="field"><label class="label" for="doc-head">表头行（第几行）</label><input class="input" type="number" id="doc-head" min="1" max="' + Math.max(1, (sheet && sheet.rows ? sheet.rows.length : 1)) + '" value="' + (st.headerRow + 1) + '"></div>' +
      '<div class="grid g2">' + DOC_FIELDS.map(([field, label]) =>
        '<div class="field"><label class="label" for="doc-map-' + field + '">' + label + '</label><select class="input" data-docmap="' + field + '" id="doc-map-' + field + '"><option value="">未映射</option>' +
        headers.filter(Boolean).map(h => '<option value="' + esc(h) + '"' + (st.mapping[field] === h ? " selected" : "") + '>' + esc(h) + '</option>').join("") + '</select></div>').join("") + '</div>' +
      '<div class="row" style="margin-top:.5rem;gap:.4rem"><input class="input" id="doc-tpl-name" placeholder="模板名称" style="flex:1"><button class="btn s" id="doc-tpl-save">保存映射模板</button>' +
      (templates.length ? '<select class="input" id="doc-tpl-apply" style="max-width:160px"><option value="">应用模板…</option>' + templates.map(n => '<option value="' + esc(n) + '">' + esc(n) + '</option>').join("") + '</select>' : "") + '</div></div>';
  }
  if(st.drafts.length){
    html += '<div class="card"><div class="label">试卷信息</div><div class="grid g2">' +
      '<div class="field"><label class="label" for="doc-title">试卷名称</label><input class="input" id="doc-title" value="' + esc(st.title) + '"></div>' +
      '<div class="field"><label class="label" for="doc-subject">科目（可选）</label><input class="input" id="doc-subject" value="' + esc(st.subject) + '"></div></div></div>';
    if(st.warnings && st.warnings.length) html += '<div class="card"><div class="hint">' + st.warnings.slice(0, 6).map(esc).join("<br>") + '</div></div>';
    html += '<div class="card"><div class="row"><b>题目预览与校对（' + st.drafts.length + ' 题）</b><span class="grow"></span><button class="btn p" id="doc-apply">导入题库</button></div>' +
      st.drafts.map((d, i) => {
        const conf = Math.round((+d.confidence || 0) * 100);
        return '<div class="card" style="margin-top:.6rem;background:var(--card2,#fafbff)" data-draft="' + i + '">' +
          '<div class="row" style="gap:.4rem;margin-bottom:.4rem"><b>#' + (i + 1) + '</b>' +
            (d.sourcePage ? '<span class="badge gray">第 ' + d.sourcePage + ' 页</span>' : "") +
            (d.sourceSheet ? '<span class="badge gray">' + esc(d.sourceSheet) + '</span>' : "") +
            '<span class="badge ' + (conf >= 80 ? "ok" : "warn") + '">置信度 ' + conf + '%</span><span class="grow"></span>' +
            '<button class="btn s d" data-ddel="' + i + '">删除</button></div>' +
          '<div class="field"><label class="label">题干</label><textarea class="textarea" data-dfield="question" data-di="' + i + '">' + esc(d.question || "") + '</textarea></div>' +
          '<div class="row" style="gap:.4rem;flex-wrap:wrap">' +
            '<select class="input" data-dtype="' + i + '" style="max-width:120px">' + TYPE_ORDER.map(t => '<option value="' + t + '"' + (d.type === t ? " selected" : "") + '>' + typeName(t) + '</option>').join("") + '</select>' +
            '<input class="input" data-dscore="' + i + '" type="number" min="1" max="100" value="' + (+d.score || 5) + '" style="max-width:80px" title="分值">' +
            '<input class="input" data-dtags="' + i + '" placeholder="标签（; 分隔）" value="' + esc((d.tags || []).join("; ")) + '" style="flex:1;min-width:120px">' +
          '</div>' +
          '<div class="field"><label class="label">选项（用 ; 或换行分隔）</label><textarea class="textarea" data-doptions="' + i + '" style="min-height:3.2rem">' + esc((d.options || []).join("; ")) + '</textarea></div>' +
          '<div class="field"><label class="label">答案</label><input class="input" data-dfield="answer" data-di="' + i + '" value="' + esc(d.answer || "") + '"></div>' +
          '<div class="field"><label class="label">解析（可选）</label><textarea class="textarea" data-dfield="explanation" data-di="' + i + '" style="min-height:3.2rem">' + esc(d.explanation || "") + '</textarea></div>' +
          ((d.warnings || []).length ? '<div class="hint" style="color:#c2410c">' + d.warnings.map(esc).join("；") + '</div>' : "") +
        '</div>';
      }).join("") + '</div>';
  }
  $view.innerHTML = html;
  const fi = $("#doc-file");
  if(fi) fi.onchange = async () => {
    const f = (fi.files && fi.files[0]) || null; if(!f) return;
    docResetWeb(); DOC_UI.fileName = f.name; DOC_UI.bytes = new Uint8Array(await f.arrayBuffer()); DOC_UI.title = f.name.replace(/\.[^.]+$/, "");
    ROUTES.importdoc({}); setTimeout(() => { docParseFileWeb(); }, 30);
  };
  const shSel = $("#doc-sheet"); if(shSel) shSel.onchange = () => { DOC_UI.sheetIndex = +shSel.value || 0; DOC_UI.headerRow = 0; const s = DOC_UI.sheets[DOC_UI.sheetIndex]; DOC_UI.mapping = xlsxDefaultMappingWeb(s ? (s.rows[0] || []) : []); docReparseXlsxWeb(); };
  const hd = $("#doc-head"); if(hd) hd.onchange = () => {
    DOC_UI.headerRow = Math.max(0, (+hd.value || 1) - 1);
    const s = DOC_UI.sheets[DOC_UI.sheetIndex] || DOC_UI.sheets[0];
    DOC_UI.mapping = xlsxDefaultMappingWeb(s && s.rows ? (s.rows[DOC_UI.headerRow] || []) : []);
    docReparseXlsxWeb();
  };
  $view.querySelectorAll("[data-docmap]").forEach(sel => sel.onchange = () => { const f = sel.dataset.docmap; if(sel.value) DOC_UI.mapping[f] = sel.value; else delete DOC_UI.mapping[f]; docReparseXlsxWeb(); });
  const tplSave = $("#doc-tpl-save"); if(tplSave) tplSave.onclick = () => { const n = ($("#doc-tpl-name").value || "").trim(); if(!n){ toast("请输入模板名称","warn"); return; } DB.importTemplates[n] = clone(DOC_UI.mapping); saveDB(true); toast("已保存映射模板：" + n,"ok"); ROUTES.importdoc({}); };
  const tplApply = $("#doc-tpl-apply"); if(tplApply) tplApply.onchange = () => { const n = tplApply.value; if(!n) return; DOC_UI.mapping = clone(DB.importTemplates[n] || {}); docReparseXlsxWeb(); };
  const titleEl = $("#doc-title"); if(titleEl) titleEl.oninput = () => DOC_UI.title = titleEl.value;
  const subjEl = $("#doc-subject"); if(subjEl) subjEl.oninput = () => DOC_UI.subject = subjEl.value;
  $view.querySelectorAll("[data-dfield]").forEach(el => el.oninput = () => { const i = +el.dataset.di; if(DOC_UI.drafts[i]) DOC_UI.drafts[i][el.dataset.dfield] = el.value; });
  $view.querySelectorAll("[data-dtype]").forEach(el => el.onchange = () => { const i = +el.dataset.dtype; if(DOC_UI.drafts[i]) DOC_UI.drafts[i].type = el.value; });
  $view.querySelectorAll("[data-dscore]").forEach(el => el.onchange = () => { const i = +el.dataset.dscore; if(DOC_UI.drafts[i]) DOC_UI.drafts[i].score = +el.value || 5; });
  $view.querySelectorAll("[data-dtags]").forEach(el => el.oninput = () => { const i = +el.dataset.dtags; if(DOC_UI.drafts[i]) DOC_UI.drafts[i].tags = splitListWeb(el.value); });
  $view.querySelectorAll("[data-doptions]").forEach(el => el.oninput = () => { const i = +el.dataset.doptions; if(DOC_UI.drafts[i]) DOC_UI.drafts[i].options = splitListWeb(el.value); });
  $view.querySelectorAll("[data-ddel]").forEach(el => el.onclick = () => { DOC_UI.drafts.splice(+el.dataset.ddel, 1); ROUTES.importdoc({}); });
  const apply = $("#doc-apply"); if(apply) apply.onclick = () => {
    const out = applyDraftsWeb(DOC_UI.drafts, DOC_UI.title || DOC_UI.fileName.replace(/\.[^.]+$/, ""), DOC_UI.subject, 30);
    toast(out.message, out.added > 0 ? "ok" : "bad", 5200);
    if(out.added > 0){ docResetWeb(); go("detail", { id:out.paperId }); }
  };
};

/* ---------- 路由：完整备份与资源 ---------- */
let BACKUP_UI = { message:"", busy:false };
async function refreshBackupHistoryWeb(){
  const box = document.getElementById("bk-hist"); if(!box) return;
  const list = await listBackupsWeb();
  if(!list.length){ box.innerHTML = '<div class="hint">还没有备份记录</div>'; return; }
  box.innerHTML = list.map(b => '<div class="card" style="margin-top:.5rem"><div class="row"><b>' + (b.auto ? "自动备份" : "手动备份") + '</b><span class="grow"></span><span class="badge gray">' + Math.round((b.size || 0) / 1024) + ' KB</span></div>' +
    '<div class="hint">' + esc(fmtDate(b.createdAt)) + ' · ' + (b.counts.papers || 0) + ' 套卷 · ' + (b.counts.records || 0) + ' 条记录 · ' + (b.counts.assets || 0) + ' 资源</div>' +
    '<div class="row" style="gap:.4rem;margin-top:.4rem"><button class="btn s p" data-bk-restore="' + esc(b.id) + '">恢复</button><button class="btn s" data-bk-download="' + esc(b.id) + '">下载</button><span class="grow"></span><button class="btn s d" data-bk-del="' + esc(b.id) + '">删除</button></div></div>').join("");
  box.querySelectorAll("[data-bk-download]").forEach(btn => btn.onclick = async () => {
    const rec = await idbGetWeb("backups", btn.dataset.bkDownload); if(!rec || !rec.bytes){ toast("备份文件不存在","bad"); return; }
    downloadBytesWeb(rec.fileName, rec.bytes instanceof Uint8Array ? rec.bytes : new Uint8Array(rec.bytes), "application/zip");
  });
  box.querySelectorAll("[data-bk-restore]").forEach(btn => btn.onclick = async () => {
    const rec = await idbGetWeb("backups", btn.dataset.bkRestore); if(!rec || !rec.bytes){ toast("备份文件不存在","bad"); return; }
    const ok = await confirmBox({ title:"从完整备份恢复？", text:"将用「" + rec.fileName + "」替换当前试卷、错题、记录、学习数据、考试计划与图片资源；校验失败不会修改现有数据。", okText:"恢复", danger:true });
    if(!ok) return;
    const res = await restoreBackupBytesWeb(rec.bytes instanceof Uint8Array ? rec.bytes : new Uint8Array(rec.bytes));
    toast(res.message, res.ok ? "ok" : "bad", 5200);
    if(res.ok) render();
  });
  box.querySelectorAll("[data-bk-del]").forEach(btn => btn.onclick = async () => {
    await idbDeleteWeb("backups", btn.dataset.bkDel).catch(()=>{});
    refreshBackupHistoryWeb();
  });
}
ROUTES.backup = function(){
  const $ = s => $view.querySelector(s);
  const assets = (DB.assets && DB.assets.items) || [];
  const missing = assets.filter(m => m && m.assetId && !ASSET_MEM[m.assetId]);
  const totalBytes = assets.reduce((n, m) => n + (ASSET_MEM[m.assetId] ? dataUrlToBytesWeb(ASSET_MEM[m.assetId]).length : 0), 0);
  $view.innerHTML =
    '<div class="hero"><h2>完整备份与资源</h2><p>ZIP 包含全部题目、错题、记录、学习数据、知识点、AI 分析、备考计划与图片资源，带 manifest 与 SHA-256 校验；iOS 与网页版可互相恢复。</p></div>' +
    (BACKUP_UI.message ? '<div class="card"><div class="hint">' + esc(BACKUP_UI.message) + '</div></div>' : "") +
    '<div class="card"><div class="label">备份概览</div>' +
      '<div class="hint">' + DB.papers.length + ' 套试卷 · ' + DB.records.length + ' 条记录 · ' + assets.length + ' 个资源（' + (totalBytes / 1024 / 1024).toFixed(1) + ' MB）' + (missing.length ? ' · <b style="color:#dc2626">' + missing.length + ' 个资源缺失</b>' : '') + '</div>' +
      '<div class="row" style="gap:.5rem;margin-top:.6rem;flex-wrap:wrap"><button class="btn p" id="bk-create">立即完整备份</button><button class="btn" id="bk-pick">从备份文件恢复</button><input type="file" id="bk-file" accept=".zip,application/zip" style="display:none"></div></div>' +
    '<div class="card"><div class="label">自动备份</div>' +
      '<label class="row" style="gap:.5rem;cursor:pointer"><input type="checkbox" id="bk-auto"' + (cfg("backup.autoEnabled") ? " checked" : "") + '> 每天最多自动备份一次（保存在浏览器 IndexedDB）</label>' +
      '<div class="field" style="margin-top:.5rem"><label class="label" for="bk-keep">自动备份保留份数</label><input class="input" type="number" id="bk-keep" min="1" max="20" value="' + (cfg("backup.keepCount") || 3) + '"></div></div>' +
    '<div class="card"><div class="label">备份历史</div><div id="bk-hist"><div class="hint">正在读取…</div></div></div>' +
    '<div class="card"><div class="row"><b>图片与附件资源（' + assets.length + '）</b><span class="grow"></span><button class="btn s" id="bk-migrate">迁移内嵌图片</button></div>' +
      (missing.length ? '<div class="hint" style="color:#c2410c;margin-top:.5rem">缺失资源：' + missing.slice(0, 8).map(m => esc(m.assetId)).join("、") + (missing.length > 8 ? ' …' : '') + '</div>' : '<div class="hint" style="margin-top:.5rem">所有已登记资源文件都在本机 IndexedDB 中。</div>') +
      (assets.length ? '<div class="hint" style="margin-top:.4rem">' + assets.slice(0, 12).map(m => esc(m.assetId) + " · " + esc(m.role) + " · " + Math.round((m.size || 0) / 1024) + " KB").join("<br>") + (assets.length > 12 ? "<br>…" : "") + '</div>' : "") + '</div>';
  refreshBackupHistoryWeb();
  $("#bk-create").onclick = async () => {
    const btn = $("#bk-create"); btn.disabled = true; btn.textContent = "正在备份…";
    const out = await createBackupWeb(false, "手动备份");
    btn.disabled = false; btn.textContent = "立即完整备份";
    if(out){
      downloadBytesWeb(out.fileName, out.bytes, "application/zip");
      BACKUP_UI.message = "已创建完整备份：" + out.fileName + "（" + Math.round(out.bytes.length / 1024) + " KB）" + (out.warnings.length ? " ⚠️ " + out.warnings.length + " 个资源缺失未写入" : "");
      toast(BACKUP_UI.message, "ok", 4200);
      ROUTES.backup();
    } else toast("备份失败","bad");
  };
  $("#bk-pick").onclick = () => $("#bk-file").click();
  $("#bk-file").onchange = async () => {
    const f = ($("#bk-file").files || [])[0]; if(!f) return;
    if(!f.name.toLowerCase().endsWith(".zip")){ toast("请选择 .zip 备份文件","warn"); return; }
    const ok = await confirmBox({ title:"从备份文件恢复？", text:"将用「" + f.name + "」替换当前全部数据与资源；校验失败不会修改现有数据。", okText:"恢复", danger:true });
    if(!ok) return;
    const bytes = new Uint8Array(await f.arrayBuffer());
    const res = await restoreBackupBytesWeb(bytes);
    toast(res.message, res.ok ? "ok" : "bad", 5200);
    BACKUP_UI.message = res.message; if(res.ok) render();
  };
  $("#bk-auto").onchange = () => { DB.settings.backup.autoEnabled = $("#bk-auto").checked; saveDB(true); toast(DB.settings.backup.autoEnabled ? "已开启自动备份" : "已关闭自动备份","ok"); };
  $("#bk-keep").onchange = () => { DB.settings.backup.keepCount = Math.max(1, Math.min(20, +$("#bk-keep").value || 3)); saveDB(true); };
  $("#bk-migrate").onclick = () => { const n = migrateLegacyAssetsWeb(); if(!n) toast("没有需要迁移的内嵌图片","ok"); ROUTES.backup(); };
};

/* ---------- 路由：数据检查与去重 ---------- */
let CHECK_UI = null;
function checkRunWeb(){
  CHECK_UI.tab = CHECK_UI.tab || 0;
  CHECK_UI.issues = checkDataWeb().issues;
  CHECK_UI.dups = findDuplicatesWeb(DB.papers || []);
  CHECK_UI.keep = CHECK_UI.keep || {};
}
ROUTES.check = function(){
  const $ = s => $view.querySelector(s);
  if(!CHECK_UI) CHECK_UI = { tab:0, issues:null, dups:null, keep:{}, message:"", loading:false };
  const st = CHECK_UI;
  if(!st.issues || !st.dups){
    $view.innerHTML = '<div class="hero"><h2>数据检查与去重</h2><p>正在扫描题库、学习数据与资源引用…</p></div>';
    setTimeout(() => { checkRunWeb(); ROUTES.check(); }, 30);
    return;
  }
  const issueHTML = st.issues.length ? st.issues.slice(0, 300).map((it, idx) =>
    '<div class="card" style="margin-top:.5rem"><div class="row" style="gap:.4rem"><span class="badge ' + (it.severity === "error" ? "bad" : "warn") + '">' + (it.severity === "error" ? "错误" : "警告") + '</span><code class="small muted">' + esc(it.code) + '</code><span class="grow"></span>' +
      (it.autoFixable ? '<button class="btn s" data-cfix="' + idx + '">修复</button>' : "") + '</div>' +
      '<div class="small" style="margin-top:.3rem">' + esc(it.message) + '</div>' +
      ((it.paperTitle || it.questionRef) ? '<div class="hint">' + esc(it.paperTitle) + (it.questionRef ? ' · ' + esc(it.questionRef) : "") + (it.questionRef ? ' <a href="#/qdetail?ref=' + encodeURIComponent(it.questionRef) + '">查看</a>' : "") + '</div>' : "") + '</div>').join("") + (st.issues.length > 300 ? '<div class="hint" style="margin-top:.5rem">仅显示前 300 条，共 ' + st.issues.length + ' 条</div>' : "") :
    '<div class="card" style="margin-top:.5rem"><div class="hint">没有发现问题：题库、学习数据与资源引用检查通过。</div></div>';
  const dupHTML = st.dups.length ? st.dups.map((g, gi) => {
    const keep = st.keep[g.id] || (g.items[0] && g.items[0].ref) || "";
    const lv = g.level === "exact" ? "完全重复" : (g.level === "high" ? "高度相似" : "内容相关");
    const tone = g.level === "exact" ? "bad" : (g.level === "high" ? "warn" : "gray");
    return '<div class="card" style="margin-top:.6rem"><div class="row" style="gap:.4rem"><span class="badge ' + tone + '">' + lv + '</span><span class="hint">' + Math.round(g.similarity * 100) + '%</span><span class="grow"></span><span class="hint">' + esc((g.reason || []).join(" · ")) + '</span></div>' +
      g.items.map(it => '<label class="row" style="gap:.5rem;align-items:flex-start;margin-top:.5rem;cursor:pointer;padding:.5rem;border-radius:8px;background:rgba(120,130,160,.08)"><input type="radio" name="keep-' + gi + '" data-keep="' + esc(g.id) + '" value="' + esc(it.ref) + '"' + (keep === it.ref ? " checked" : "") + '><div><div class="small">' + esc(it.questionPreview) + '</div><div class="hint">' + esc(it.paperTitle) + ' · ' + esc(it.ref) + '</div></div></label>').join("") +
      '<div class="row" style="margin-top:.5rem"><span class="grow"></span><button class="btn s p" data-merge="' + esc(g.id) + '">合并到选中题</button></div></div>';
  }).join("") : '<div class="card" style="margin-top:.5rem"><div class="hint">没有发现重复题目。按题干/选项/答案/题型归一化比较；相同题干不同答案不会自动合并。</div></div>';
  $view.innerHTML =
    '<div class="hero"><h2>数据检查与去重</h2><p>检查题干/答案/分值/题型/标签/资源引用/学习数据悬空引用；重复题先给候选组，由你确认保留哪道题并保留旧引用映射。</p></div>' +
    '<div class="row" style="gap:.4rem;margin-bottom:.5rem"><button class="chip ' + (st.tab === 0 ? "on" : "") + '" data-ctab="0">数据检查（' + st.issues.length + '）</button><button class="chip ' + (st.tab === 1 ? "on" : "") + '" data-ctab="1">题目去重（' + st.dups.length + '）</button><span class="grow"></span><button class="btn s" id="cfixall">一键修复可修复项</button><button class="btn s" id="crun">重新检查</button></div>' +
    (st.message ? '<div class="card"><div class="hint">' + esc(st.message) + '</div></div>' : "") +
    (st.tab === 0 ? issueHTML : dupHTML);
  $view.querySelectorAll("[data-ctab]").forEach(b => b.onclick = () => { CHECK_UI.tab = +b.dataset.ctab; ROUTES.check(); });
  $("#crun").onclick = () => { CHECK_UI.issues = null; CHECK_UI.dups = null; ROUTES.check(); };
  $("#cfixall").onclick = async () => {
    const fixable = CHECK_UI.issues.filter(x => x.autoFixable);
    if(!fixable.length){ toast("没有可自动修复项","ok"); return; }
    const ok = await confirmBox({ title:"自动修复 " + fixable.length + " 项？", text:"会修复分值/非法标签/异常选项/孤立资源与指向不存在题目的引用，不删除题目与历史记录。", okText:"修复" });
    if(!ok) return;
    const res = fixAllDataWeb();
    CHECK_UI.issues = null; CHECK_UI.dups = null; CHECK_UI.message = "自动修复 " + res.fixed + " 项" + (res.failed ? "，另有 " + res.failed + " 项需手动处理" : "");
    ROUTES.check();
  };
  $view.querySelectorAll("[data-cfix]").forEach(b => b.onclick = () => {
    const issue = CHECK_UI.issues[+b.dataset.cfix]; if(!issue) return;
    if(applyDataFixWeb(issue)){ CHECK_UI.message = "已修复：" + issue.message; CHECK_UI.issues = null; CHECK_UI.dups = null; ROUTES.check(); }
    else toast("该项无法自动修复","warn");
  });
  $view.querySelectorAll("[data-keep]").forEach(r => r.onchange = () => { if(r.checked) CHECK_UI.keep[r.dataset.keep] = r.value; });
  $view.querySelectorAll("[data-merge]").forEach(b => b.onclick = async () => {
    const g = CHECK_UI.dups.find(x => x.id === b.dataset.merge); if(!g) return;
    const keep = CHECK_UI.keep[g.id] || (g.items[0] && g.items[0].ref);
    const ok = await confirmBox({ title:"合并重复题？", text:"将把其他题的学习状态、专题、复习与知识点迁移到保留题，保留旧引用映射并从原试卷移除重复题。", okText:"合并", danger:true });
    if(!ok) return;
    const n = mergeDuplicateGroupWeb(g, keep);
    CHECK_UI.issues = null; CHECK_UI.dups = null; CHECK_UI.message = n > 0 ? "已合并 " + n + " 道重复题到 " + keep : "合并没有执行";
    ROUTES.check();
  });
};
/* ---------- 路由：知识点管理 ---------- */
async function editKpDialogWeb(existing){
  const name = await promptBox({ title:existing ? "编辑知识点名称" : "新建知识点", label:"名称", placeholder:"如：树与二叉树", value:existing ? existing.name : "" });
  if(name === null || !String(name).trim()) return;
  const aliases = await promptBox({ title:"别名（用 ; 或逗号分隔，可留空）", value:existing ? (existing.aliases || []).join("; ") : "" });
  if(aliases === null) return;
  const desc = await promptBox({ title:"说明（可留空）", value:existing ? (existing.description || "") : "" });
  if(desc === null) return;
  const aliasList = splitListWeb(String(aliases).replace(/,/g, ";"));
  if(existing) updateKpWeb(existing.id, String(name).trim(), aliasList, String(desc), existing.parentId || "");
  else addKpWeb(String(name).trim(), aliasList, String(desc), "");
}
ROUTES.knowledge = function(){
  const kps = activeKpsWeb();
  const links = resolvedKnowledgeLinksWeb();
  $view.innerHTML = '<div class="hero"><h2>知识点管理</h2><p>知识点手动维护（可加别名）；在题目详情里手动关联、用标签建议或确认 AI 建议。学习报告按关联题目计算掌握度，样本少于 5 题显示数据不足。</p></div>' +
    '<div class="row" style="margin-bottom:.5rem"><span class="grow"></span><button class="btn p" id="kp-add">＋ 新建知识点</button></div>' +
    (kps.length ? kps.map(k => {
      const n = Object.keys(links).filter(ref => (links[ref] || []).includes(k.id)).length;
      return '<div class="card" style="margin-top:.5rem"><div class="row"><b><a href="#/knowledgeDetail?id=' + encodeURIComponent(k.id) + '">' + esc(k.name) + '</a></b><span class="grow"></span><span class="badge gray">' + n + ' 题</span>' +
        '<button class="btn s" data-kpedit="' + esc(k.id) + '">编辑</button><button class="btn s d" data-kpdel="' + esc(k.id) + '">删除</button></div>' +
        ((k.aliases || []).length ? '<div class="hint">别名：' + esc(k.aliases.join("、")) + '</div>' : "") +
        (k.description ? '<div class="hint">' + esc(k.description) + '</div>' : "") + '</div>';
    }).join("") : '<div class="card"><div class="hint">还没有知识点，点击右上角新建。</div></div>');
  document.getElementById("kp-add").onclick = () => editKpDialogWeb(null);
  $view.querySelectorAll("[data-kpedit]").forEach(b => b.onclick = () => editKpDialogWeb(activeKpsWeb().find(k => k.id === b.dataset.kpedit)));
  $view.querySelectorAll("[data-kpdel]").forEach(b => b.onclick = async () => {
    const ok = await confirmBox({ title:"删除知识点？", text:"只标记删除并移除题目关联，不删除题目与历史答题记录。", okText:"删除", danger:true });
    if(ok){ deleteKpWeb(b.dataset.kpdel); ROUTES.knowledge(); }
  });
};
ROUTES.knowledgeDetail = function(params){
  const id = params && params.id;
  const kp = activeKpsWeb().find(k => k.id === id);
  if(!kp){ $view.innerHTML = '<div class="hero"><h2>知识点</h2><p>知识点不存在或已删除。</p></div><div class="card"><button class="btn" id="kp-back">返回知识点列表</button></div>'; document.getElementById("kp-back").onclick = () => go("knowledge"); return; }
  const links = resolvedKnowledgeLinksWeb();
  const refs = Object.keys(links).filter(r => (links[r] || []).includes(id)).sort();
  const report = buildReportWeb("all");
  const m = report.mastery.find(x => x.id === id);
  const pct = v => Math.round((+v || 0) * 100) + "%";
  $view.innerHTML = '<div class="hero"><h2>' + esc(kp.name) + '</h2><p>' + ((kp.aliases || []).length ? "别名：" + esc(kp.aliases.join("、")) + " · " : "") + (kp.description ? esc(kp.description) + " · " : "") + '关联 ' + refs.length + ' 题</p>' +
      '<div class="row" style="gap:.4rem;margin-top:.5rem"><button class="btn s" id="kpd-edit">编辑</button><button class="btn s p" id="kpd-practice"' + (refs.length ? "" : " disabled") + '>▶ 练习关联题</button></div></div>' +
    (m ? '<div class="card"><div class="row"><b>掌握度 ' + pct(m.mastery) + '</b><span class="grow"></span><span class="badge ' + (m.status === "mastered" || m.status === "basic" ? "ok" : (m.status === "weak" ? "bad" : "warn")) + '">' + kpStatusLabelWeb(m.status) + '</span></div>' +
      '<div class="hint" style="margin-top:.3rem">正确率 ' + pct(m.accuracy) + ' · 复习表现 ' + pct(m.reviewScore) + ' · 覆盖 ' + pct(m.coverage) + ' · 样本 ' + m.sampleCount + ' 题 · 遗忘风险 ' + pct(m.risk) + (m.sampleCount < 5 ? ' · 样本不足 5 题' : '') + '</div></div>' : "") +
    '<div class="card"><div class="label">关联题目（' + refs.length + '）</div>' +
      (refs.length ? refs.map(ref => {
        const hit = refQuestionWeb(ref); if(!hit) return "";
        return '<div class="card" style="margin-top:.5rem"><div class="row"><div class="grow"><a href="#/qdetail?ref=' + encodeURIComponent(ref) + '">' + esc(stripMarkup(hit.question.question).slice(0, 80)) + '</a><div class="hint">' + esc(hit.paper.title || "") + ' · ' + esc(typeName(hit.question.type)) + '</div></div><button class="btn s" data-kpd-unlink="' + esc(ref) + '">移除</button></div></div>';
      }).join("") : '<div class="hint" style="margin-top:.4rem">还没有关联题目：在题目详情页的知识点区域选择，或使用标签建议。</div>') + '</div>';
  document.getElementById("kpd-edit").onclick = () => editKpDialogWeb(kp);
  document.getElementById("kpd-practice").onclick = () => {
    const set = new Set(refs); const items = searchItemsWeb().filter(it => set.has(it.ref));
    if(!items.length){ toast("知识点暂无可用题目","warn"); return; }
    const built = buildPracticeWeb(items, "filtered", {}, "", "知识点练习 · " + kp.name, 0, "original", "practice");
    startBuiltPracticeWeb(built);
  };
  $view.querySelectorAll("[data-kpd-unlink]").forEach(b => b.onclick = () => {
    const ref = b.dataset.kpdUnlink; const cur = kpPointsForRefWeb(ref).map(k => k.id).filter(x => x !== id);
    setRefKpsWeb(ref, cur, "manual"); ROUTES.knowledgeDetail({ id });
  });
};

/* ---------- 路由：学习报告 ---------- */
let REPORT_UI = { period:"all", trendMode:0 };
ROUTES.report = function(){
  const rep = buildReportWeb(REPORT_UI.period);
  const pct = v => Math.round((+v || 0) * 100) + "%";
  const buckets = REPORT_UI.trendMode === 0 ? rep.daily : (REPORT_UI.trendMode === 1 ? rep.weekly : rep.monthly);
  const maxN = Math.max(1, ...buckets.map(b => b.answered));
  const weeks = (DB.examPlans && DB.examPlans.plans || []).filter(p => p.status !== "archived");
  const activeSnap = dailySnapshotWeb();
  $view.innerHTML = '<div class="hero"><h2>学习报告</h2><p>学习趋势、知识点掌握度、高频错误类型与备考进度；报告随答题记录动态计算，不直接存成静态数字。</p>' +
      '<div class="row" style="gap:.4rem;margin-top:.5rem;flex-wrap:wrap"><a class="btn s" href="#/records">成绩记录</a><a class="btn s" href="#/knowledge">知识点管理</a><a class="btn s" href="#/exams">备考计划</a></div></div>' +
    '<div class="card"><div class="row" style="gap:.4rem;flex-wrap:wrap"><button class="chip ' + (REPORT_UI.period === "7d" ? "on" : "") + '" data-rp="7d">近 7 天</button><button class="chip ' + (REPORT_UI.period === "30d" ? "on" : "") + '" data-rp="30d">近 30 天</button><button class="chip ' + (REPORT_UI.period === "all" ? "on" : "") + '" data-rp="all">全部</button></div>' +
      '<div class="grid g4" style="margin-top:.6rem;text-align:center"><div><b style="font-size:1.25rem">' + rep.answeredCount + '</b><div class="hint">答题量</div></div>' +
      '<div><b style="font-size:1.25rem">' + pct(rep.accuracy) + '</b><div class="hint">正确率</div></div>' +
      '<div><b style="font-size:1.25rem">' + Math.round(rep.avgSeconds) + 's</b><div class="hint">平均用时</div></div>' +
      '<div><b style="font-size:1.25rem">' + (rep.hasProgress ? ((rep.progressDelta >= 0 ? "+" : "") + Math.round(rep.progressDelta * 100) + "%") : "—") + '</b><div class="hint">近期进步</div></div></div></div>' +
    '<div class="card"><div class="row"><b>学习趋势</b><span class="grow"></span><button class="chip ' + (REPORT_UI.trendMode === 0 ? "on" : "") + '" data-rt="0">日</button><button class="chip ' + (REPORT_UI.trendMode === 1 ? "on" : "") + '" data-rt="1">周</button><button class="chip ' + (REPORT_UI.trendMode === 2 ? "on" : "") + '" data-rt="2">月</button></div>' +
      '<div class="row" style="align-items:flex-end;gap:4px;height:110px;margin-top:.6rem">' + buckets.map(b =>
        '<div style="flex:1;text-align:center;display:flex;flex-direction:column;justify-content:flex-end;height:100%"><div class="hint" style="font-size:.65rem">' + (b.answered || "") + '</div><div style="height:' + Math.max(4, Math.round(b.answered / maxN * 64)) + 'px;background:' + (b.answered ? "#4f6df5" : "rgba(120,130,160,.18)") + ';border-radius:4px;margin:0 auto;width:70%"></div><div class="hint" style="font-size:.62rem">' + esc(b.label) + '</div></div>').join("") + '</div>' +
      '<div class="hint" style="margin-top:.4rem">柱高表示答题量；正确率随做题记录动态计算。</div></div>' +
    '<div class="card"><div class="row"><b>知识点掌握度</b><span class="grow"></span>' + (rep.weakRefs.length ? '<button class="btn s p" id="rp-weak">练习薄弱知识点</button>' : "") + '<a class="btn s" href="#/knowledge">管理</a></div>' +
      (rep.mastery.length ? rep.mastery.slice(0, 12).map(m =>
        '<div style="margin-top:.6rem"><div class="row"><a href="#/knowledgeDetail?id=' + encodeURIComponent(m.id) + '"><b>' + esc(m.name) + '</b></a><span class="grow"></span><span class="badge ' + (m.status === "mastered" || m.status === "basic" ? "ok" : (m.status === "weak" ? "bad" : "warn")) + '">' + kpStatusLabelWeb(m.status) + '</span><span class="hint">' + pct(m.mastery) + '</span></div>' +
        '<div class="progress" style="margin-top:.25rem"><i style="width:' + Math.round(m.mastery * 100) + '%"></i></div><div class="hint">样本 ' + m.sampleCount + ' 题 · 正确率 ' + pct(m.accuracy) + ' · 复习 ' + pct(m.reviewScore) + ' · 风险 ' + pct(m.risk) + '</div></div>').join("") :
        '<div class="hint" style="margin-top:.4rem">还没有知识点。先到「知识点管理」创建并在题目详情关联题目或按标签建议。</div>') + '</div>' +
    (rep.errorTypes.length ? '<div class="card"><div class="label">高频错误类型（AI 分析）</div>' + rep.errorTypes.slice(0, 6).map(e => {
      const mx = Math.max(1, ...rep.errorTypes.map(x => x.count));
      return '<div style="margin-top:.5rem"><div class="row"><span>' + esc(e.label) + '</span><span class="grow"></span><span class="hint">' + e.count + ' 次</span></div><div class="progress" style="margin-top:.2rem"><i style="width:' + Math.round(e.count / mx * 100) + '%"></i></div></div>';
    }).join("") + '</div>' : "") +
    '<div class="card"><div class="row"><b>考试备考进度</b><span class="grow"></span><a class="btn s" href="#/exams">管理</a></div>' +
      (weeks.length ? weeks.slice(0, 4).map(p => {
        const dl = examDaysLeftForWeb(p.examAt); const ph = dl !== null ? examPhaseWeb(dl) : null;
        return '<div style="margin-top:.5rem"><div class="row"><b>' + esc(p.name) + '</b>' + (p.id === DB.examPlans.activePlanId ? '<span class="badge ok">当前</span>' : "") + '<span class="grow"></span><span class="hint">' + (dl === null ? "未设日期" : (dl > 0 ? "还有 " + dl + " 天" : (dl === 0 ? "今天考试" : "已结束"))) + '</span></div>' +
          '<div class="hint">' + (ph ? ph.label + " · " : "") + '目标 ' + (+p.targetScore || 0) + ' 分 · 每日 ' + (+p.dailyMinutes || 0) + ' 分钟' + (p.id === DB.examPlans.activePlanId && activeSnap.examPlanId ? " · 今日任务 " + (activeSnap.dueRefs.length + activeSnap.newRefs.length + activeSnap.weakRefs.length) + " 题" : "") + '</div></div>';
      }).join("") : '<div class="hint" style="margin-top:.4rem">还没有备考计划。添加考试日期与目标分数后，可查看阶段进度与每天任务。</div>') + '</div>';
  $view.querySelectorAll("[data-rp]").forEach(b => b.onclick = () => { REPORT_UI.period = b.dataset.rp; ROUTES.report(); });
  $view.querySelectorAll("[data-rt]").forEach(b => b.onclick = () => { REPORT_UI.trendMode = +b.dataset.rt; ROUTES.report(); });
  const weakBtn = document.getElementById("rp-weak"); if(weakBtn) weakBtn.onclick = () => {
    const set = new Set(rep.weakRefs); const items = searchItemsWeb().filter(it => set.has(it.ref));
    if(!items.length){ toast("薄弱知识点暂无可用题目","warn"); return; }
    const built = buildPracticeWeb(items, "filtered", {}, "", "薄弱知识点专项练习", 0, "original", "practice");
    startBuiltPracticeWeb(built);
  };
};

/* ---------- 路由：考试备考计划 ---------- */
function fmtLocalDTWeb(ms){
  const d = new Date(ms); const p = n => String(n).padStart(2, "0");
  return d.getFullYear() + "-" + p(d.getMonth()+1) + "-" + p(d.getDate()) + "T" + p(d.getHours()) + ":" + p(d.getMinutes());
}
function saveExamPlanWeb(plan){
  const t = isoNow();
  if(!plan.id){ plan.id = "exam-" + uid("e"); plan.createdAt = t; }
  plan.updatedAt = t;
  if(!Array.isArray(plan.knowledgePointIds)) plan.knowledgePointIds = [];
  const i = DB.examPlans.plans.findIndex(p => p.id === plan.id);
  if(i >= 0) DB.examPlans.plans[i] = plan; else DB.examPlans.plans.push(plan);
  if(!DB.examPlans.activePlanId) DB.examPlans.activePlanId = plan.id;
  refreshActivePlanStatusesWeb();
  saveDB(true);
}
function openExamEditorWeb(plan){
  const p = plan || { name:"", examAt:new Date(Date.now() + 30*86400000).toISOString(), targetScore:85, dailyMinutes:60, note:"", knowledgePointIds:[], strategy:{ reviewRatio:0.4, weakRatio:0.4, newRatio:0.2 }, status:"active" };
  const dateVal = p.examAt ? fmtLocalDTWeb(examDateMsWeb(p.examAt) || Date.now()) : fmtLocalDTWeb(Date.now() + 30*86400000);
  const kps = activeKpsWeb();
  const pctOf = v => Math.round((+v || 0) * 100);
  modal({ title:plan ? "编辑考试计划" : "新建考试计划", wide:true,
    body:'<div class="grid g2">' +
      '<div class="field" style="grid-column:1/-1"><label class="label" for="ex-name">考试名称</label><input class="input" id="ex-name" placeholder="如：计算机等级考试" value="' + esc(p.name || "") + '"></div>' +
      '<div class="field"><label class="label" for="ex-date">考试时间</label><input class="input" id="ex-date" type="datetime-local" value="' + dateVal + '"></div>' +
      '<div class="field"><label class="label" for="ex-score">目标分数</label><input class="input" id="ex-score" type="number" min="0" max="100" step="5" value="' + (+p.targetScore || 85) + '"></div>' +
      '<div class="field"><label class="label" for="ex-min">每日学习时间（分钟，约 2 分钟/题）</label><input class="input" id="ex-min" type="number" min="10" max="240" step="10" value="' + (+p.dailyMinutes || 60) + '"></div>' +
      '<div class="field"><label class="label" for="ex-note">备注（可选）</label><input class="input" id="ex-note" value="' + esc(p.note || "") + '"></div>' +
      '<div class="field"><label class="label" for="ex-review">复习占比 %</label><input class="input" id="ex-review" type="number" min="0" max="100" step="5" value="' + pctOf(p.strategy && p.strategy.reviewRatio) + '"></div>' +
      '<div class="field"><label class="label" for="ex-weak">薄弱占比 %</label><input class="input" id="ex-weak" type="number" min="0" max="100" step="5" value="' + pctOf(p.strategy && p.strategy.weakRatio) + '"></div>' +
      '<div class="field"><label class="label" for="ex-new">新题占比 %</label><input class="input" id="ex-new" type="number" min="0" max="100" step="5" value="' + pctOf(p.strategy && p.strategy.newRatio) + '"></div>' +
    '</div>' +
    (kps.length ? '<div class="field" style="margin-top:.6rem"><div class="label">知识点范围（不选 = 全部）</div><div class="row" style="gap:.4rem;flex-wrap:wrap">' + kps.map(k => '<label class="chip" style="cursor:pointer"><input type="checkbox" data-exkp="' + esc(k.id) + '"' + ((p.knowledgePointIds || []).includes(k.id) ? " checked" : "") + ' style="margin-right:.25rem">' + esc(k.name) + '</label>').join("") + '</div></div>' : "") +
    '<div class="hint" style="margin-top:.6rem">阶段默认：>30 天 20/30/50；15-30 天 30/40/30；7-14 天 40/40/20；1-6 天 60/40/0；考试当天 50/50/0。比例全 0 时按阶段默认；到期复习优先，题量受时间预算与每日计划约束。</div>',
    footer:'<button class="btn g" data-close>取消</button><button class="btn p" id="ex-save">保存</button>',
    onMount(root, close){
      root.querySelector("#ex-save").onclick = () => {
        const name = (root.querySelector("#ex-name").value || "").trim(); if(!name){ toast("请填写考试名称","warn"); return; }
        const dt = root.querySelector("#ex-date").value; const ms = dt ? new Date(dt).getTime() : NaN;
        if(isNaN(ms)){ toast("请选择考试时间","warn"); return; }
        const kpIds = Array.from(root.querySelectorAll("[data-exkp]:checked")).map(el => el.dataset.exkp);
        const np = Object.assign({}, p, {
          name, examAt:new Date(ms).toISOString(), targetScore:+root.querySelector("#ex-score").value || 85,
          dailyMinutes:Math.max(5, +root.querySelector("#ex-min").value || 60), note:root.querySelector("#ex-note").value || "",
          knowledgePointIds:kpIds,
          strategy:{ reviewRatio:(+root.querySelector("#ex-review").value || 0)/100, weakRatio:(+root.querySelector("#ex-weak").value || 0)/100, newRatio:(+root.querySelector("#ex-new").value || 0)/100 }
        });
        if(!plan && np.status === "completed") np.status = "active";
        saveExamPlanWeb(np); close(); toast("考试计划已保存","ok"); if(route() === "exams") ROUTES.exams(); else render();
      };
    } });
}
ROUTES.exams = function(){
  refreshActivePlanStatusesWeb();
  const plans = (DB.examPlans.plans || []).slice().sort((a,b) => String(a.examAt).localeCompare(String(b.examAt)));
  const snap = dailySnapshotWeb();
  let html = '<div class="hero"><h2>考试与备考计划</h2><p>按剩余天数自动调整复习 / 薄弱 / 新题比例；每日题量同时受学习时间和每日计划约束。考试结束后自动标记已完成。</p><div class="row" style="margin-top:.5rem"><a class="btn s" href="#/plan">每日学习计划</a><a class="btn s" href="#/report">学习报告</a></div></div>';
  if(snap.examPlanId){
    html += '<div class="card"><div class="row"><b>当前：' + esc(snap.examPlanName) + '</b><span class="grow"></span><span class="badge ok">' + esc(snap.examPhaseLabel) + '</span></div>' +
      '<div class="hint" style="margin-top:.3rem">' + (snap.examDaysLeft > 0 ? "还有 " + snap.examDaysLeft + " 天" : (snap.examDaysLeft === 0 ? "今天考试" : "已结束")) + ' · 目标 ' + (+snap.examTargetScore || 0) + ' 分 · 今日任务 ' + (snap.dueRefs.length + snap.newRefs.length + snap.weakRefs.length) + ' 题（复习 ' + snap.dueRefs.length + ' / 薄弱 ' + snap.weakRefs.length + ' / 新题 ' + snap.newRefs.length + '）· 预计 ' + snap.estimatedMinutes + ' 分钟</div></div>';
  }
  html += '<div class="row" style="margin-bottom:.5rem"><span class="grow"></span><button class="btn p" id="ex-add">＋ 新建考试计划</button></div>';
  if(!plans.length) html += '<div class="card"><div class="hint">还没有考试计划。添加考试日期、目标分数与每日学习时间，首页会自动按阶段安排任务。</div></div>';
  else plans.forEach(p => {
    const st = activeEffectiveStatusWeb(p); const dl = examDaysLeftForWeb(p.examAt); const ph = dl !== null ? examPhaseWeb(dl) : null;
    const isActive = DB.examPlans.activePlanId === p.id && st === "active";
    const stLabel = ({ active:"进行中", paused:"已暂停", archived:"已归档", completed:"已完成" })[st] || st;
    html += '<div class="card" style="margin-top:.5rem"><div class="row"><b>' + esc(p.name) + '</b>' + (isActive ? '<span class="badge ok">当前</span>' : "") + '<span class="grow"></span><span class="badge ' + (st === "active" ? "ok" : (st === "completed" ? "gray" : "warn")) + '">' + stLabel + '</span></div>' +
      '<div class="hint" style="margin-top:.3rem">' + (dl === null ? "日期未设置" : (dl > 0 ? "还有 " + dl + " 天" : (dl === 0 ? "今天考试" : "已结束"))) + (ph ? " · " + ph.label : "") + ' · 目标 ' + (+p.targetScore || 0) + ' 分 · 每日 ' + (+p.dailyMinutes || 0) + ' 分钟</div>' +
      '<div class="hint">复习 ' + Math.round((p.strategy.reviewRatio || 0)*100) + '% · 薄弱 ' + Math.round((p.strategy.weakRatio || 0)*100) + '% · 新题 ' + Math.round((p.strategy.newRatio || 0)*100) + '%' + ((p.knowledgePointIds || []).length ? ' · 范围 ' + p.knowledgePointIds.length + ' 个知识点' : "") + '</div>' +
      '<div class="row" style="gap:.4rem;margin-top:.5rem;flex-wrap:wrap">' +
        (st !== "completed" && st !== "archived" && !isActive ? '<button class="btn s p" data-exact="set" data-exid="' + esc(p.id) + '">设为当前</button>' : "") +
        (st === "active" ? '<button class="btn s" data-exact="pause" data-exid="' + esc(p.id) + '">暂停</button>' : "") +
        (st === "paused" ? '<button class="btn s" data-exact="resume" data-exid="' + esc(p.id) + '">恢复</button>' : "") +
        '<button class="btn s" data-exedit="' + esc(p.id) + '">编辑</button><span class="grow"></span>' +
        '<button class="btn s" data-exact="archive" data-exid="' + esc(p.id) + '">归档</button><button class="btn s d" data-exdel="' + esc(p.id) + '">删除</button>' +
      '</div></div>';
  });
  $view.innerHTML = html;
  document.getElementById("ex-add").onclick = () => openExamEditorWeb(null);
  $view.querySelectorAll("[data-exedit]").forEach(b => b.onclick = () => openExamEditorWeb(DB.examPlans.plans.find(p => p.id === b.dataset.exedit)));
  $view.querySelectorAll("[data-exact]").forEach(b => b.onclick = () => {
    const p = DB.examPlans.plans.find(x => x.id === b.dataset.exid); if(!p) return;
    const act = b.dataset.exact;
    if(act === "set"){ DB.examPlans.activePlanId = p.id; if(p.status === "paused") p.status = "active"; p.updatedAt = isoNow(); saveDB(true); }
    else if(act === "pause"){ p.status = "paused"; p.updatedAt = isoNow(); if(DB.examPlans.activePlanId === p.id){ const nxt = DB.examPlans.plans.find(x => x.id !== p.id && activeEffectiveStatusWeb(x) === "active"); DB.examPlans.activePlanId = nxt ? nxt.id : ""; } saveDB(true); }
    else if(act === "resume"){ p.status = "active"; p.updatedAt = isoNow(); if(!DB.examPlans.activePlanId) DB.examPlans.activePlanId = p.id; saveDB(true); }
    else if(act === "archive"){ p.status = "archived"; p.updatedAt = isoNow(); if(DB.examPlans.activePlanId === p.id){ const nxt = DB.examPlans.plans.find(x => x.id !== p.id && activeEffectiveStatusWeb(x) === "active"); DB.examPlans.activePlanId = nxt ? nxt.id : ""; } saveDB(true); }
    ROUTES.exams();
  });
  $view.querySelectorAll("[data-exdel]").forEach(b => b.onclick = async () => {
    const ok = await confirmBox({ title:"删除考试计划？", text:"只删除备考计划，不影响题库、错题与历史记录。", okText:"删除", danger:true });
    if(!ok) return;
    DB.examPlans.plans = DB.examPlans.plans.filter(p => p.id !== b.dataset.exdel);
    if(DB.examPlans.activePlanId === b.dataset.exdel){ const nxt = DB.examPlans.plans.find(p => activeEffectiveStatusWeb(p) === "active"); DB.examPlans.activePlanId = nxt ? nxt.id : ""; }
    saveDB(true); ROUTES.exams();
  });
};

/* ---------- AI 错题分析弹窗（成绩页 / 错题集共用） ---------- */
function openWrongAnalysisWeb(ref, question, userAnswer, attemptId){
  const q = stripDisplay(question);
  const ua = Array.isArray(userAnswer) ? userAnswer.join("") : String(userAnswer === undefined || userAnswer === null ? "" : userAnswer);
  let state = { loading:false, error:"", analysis:findAnalysisWeb(ref, q, ua), forceNext:false };
  modal({ title:"AI 错题分析", wide:true, body:'<div id="wa-wrap"></div>', footer:"",
    onMount(root, close){
      const paint = () => {
        const wrap = document.getElementById("wa-wrap"); if(!wrap) return;
        const correct = displayAnswer(q);
        let html = '<div class="card"><div class="label">你的作答</div><div>' + (ua ? esc(ua) : "（未作答）") + ' <span class="hint">标准答案：' + esc(correct) + '</span></div></div>';
        if(state.loading) html += '<div class="card"><div class="hint">AI 正在分析错因…</div></div>';
        if(state.error) html += '<div class="card"><div class="hint" style="color:#c2410c">⚠️ ' + esc(state.error) + '</div></div>';
        const a = state.analysis;
        if(a){
          if(analysisQuestionChangedWeb(a)) html += '<div class="card"><div class="hint" style="color:#c2410c">题目内容已修改，以下分析基于旧快照。</div></div>';
          const curType = a.userCorrectedType || analysisNormalizeTypeWeb(a.analysis && a.analysis.errorType);
          html += '<div class="card"><div class="row"><b>错误类型</b><span class="grow"></span><select class="input" id="wa-type" style="max-width:170px">' + ANALYSIS_ERROR_TYPES.map(t => '<option value="' + t + '"' + (curType === t ? " selected" : "") + '>' + esc(ANALYSIS_ERROR_LABELS[t]) + '</option>').join("") + '</select></div>';
          if(a.analysis.reason) html += '<div style="margin-top:.5rem"><b>错在哪里</b><div class="small" style="margin-top:.2rem">' + esc(a.analysis.reason) + '</div></div>';
          if(a.analysis.correctExplanation) html += '<div style="margin-top:.5rem"><b>正确思路</b><div class="small" style="margin-top:.2rem">' + esc(a.analysis.correctExplanation) + '</div></div>';
          if(a.analysis.memoryTip) html += '<div style="margin-top:.5rem"><b>记忆技巧</b><div class="small" style="margin-top:.2rem">' + esc(a.analysis.memoryTip) + '</div></div>';
          if(a.analysis.knowledgePoint){
            const linked = kpPointsForRefWeb(ref).some(k => k.name === a.analysis.knowledgePoint);
            html += '<div class="row" style="margin-top:.5rem"><span>建议知识点：<b>' + esc(a.analysis.knowledgePoint) + '</b></span><span class="grow"></span><button class="btn s" id="wa-kp"' + (linked ? " disabled" : "") + '>' + (linked ? "已关联" : "确认关联") + '</button></div>';
          }
          if((a.analysis.suggestedActions || []).length) html += '<div class="row" style="gap:.4rem;margin-top:.6rem;flex-wrap:wrap">' + a.analysis.suggestedActions.map(act =>
            '<button class="btn s g" data-wa-act="' + esc(act) + '">✓ ' + ({ review:"加入间隔复习", practice_similar:"专项练习巩固", add_collection:"加入专题夹", re_learn:"关联知识点" }[act] || act) + '</button>').join("") + '</div>';
          html += '<div class="row" style="gap:.4rem;margin-top:.6rem"><button class="btn s" id="wa-again">重新分析</button><button class="btn s d" id="wa-del">删除分析</button><span class="grow"></span><span class="hint">' + esc(a.model || "") + '</span></div></div>';
        } else if(!state.loading){
          html += '<div class="card"><div class="hint">AI 会分析错误类型、错因、正确思路、记忆技巧与建议动作；结果保存在本机，不自动修改标准答案。</div><div class="row" style="margin-top:.6rem"><button class="btn p" id="wa-start">✨ 开始 AI 分析</button></div></div>';
        }
        wrap.innerHTML = html;
        const start = document.getElementById("wa-start"); if(start) start.onclick = async () => {
          const ok = await confirmBox({ title:"用 AI 分析这道错题？", text:"将把题目、选项、标准答案与你的作答发送到已配置的 AI 接口；历史作答摘要发送受设置开关控制，AI 不会修改标准答案。", okText:"开始分析" });
          if(ok) run(false);
        };
        const typeSel = document.getElementById("wa-type"); if(typeSel) typeSel.onchange = () => {
          if(!state.analysis) return;
          state.analysis.userCorrectedType = typeSel.value === "unknown" ? "" : typeSel.value;
          state.analysis.updatedAt = isoNow(); saveDB(true);
        };
        const kpBtn = document.getElementById("wa-kp"); if(kpBtn) kpBtn.onclick = () => { if(state.analysis){ confirmSuggestedKpWeb(ref, state.analysis.analysis.knowledgePoint); kpBtn.disabled = true; kpBtn.textContent = "已关联"; toast("已关联知识点：" + state.analysis.analysis.knowledgePoint,"ok"); } };
        const again = document.getElementById("wa-again"); if(again) again.onclick = () => run(true);
        const del = document.getElementById("wa-del"); if(del) del.onclick = async () => {
          if(!state.analysis) return;
          const ok = await confirmBox({ title:"删除这条 AI 分析？", okText:"删除", danger:true });
          if(!ok) return;
          DB.aiAnalyses = (DB.aiAnalyses || []).filter(x => x.id !== state.analysis.id); state.analysis = null; saveDB(true); paint();
        };
        wrap.querySelectorAll("[data-wa-act]").forEach(b => b.onclick = () => {
          const act = b.dataset.waAct;
          if(act === "review"){ addToReviewWeb(ref, true); toast("已加入间隔复习","ok"); }
          else if(act === "practice_similar"){
            const tags = new Set(q.tags || []);
            const items = searchItemsWeb().filter(it => it.ref === resolveRefWeb(ref) || (it.question.tags || []).some(t => tags.has(t)));
            const built = buildPracticeWeb(items, "wrong", {}, "", "巩固练习 · 相似题", 10, "original", "practice");
            if(!built){ toast("没有可用的相关题目","warn"); return; }
            close(); startBuiltPracticeWeb(built);
          } else if(act === "add_collection"){ toast("可在题目详情页加入专题夹","warn",3600); }
          else if(act === "re_learn"){ if(state.analysis && state.analysis.analysis.knowledgePoint){ confirmSuggestedKpWeb(ref, state.analysis.analysis.knowledgePoint); toast("已关联知识点","ok"); } else toast("AI 未给出明确知识点","warn"); }
        });
      };
      const run = async (force) => {
        if(state.loading) return;
        state.loading = true; state.error = ""; paint();
        try{ state.analysis = await analyzeWrongWeb(ref, q, ua, attemptId || "", force); }
        catch(e){ state.error = (e && e.message) ? e.message : String(e); }
        state.loading = false; paint();
      };
      paint();
    } });
}
/* ---------- 路由：提醒 / PWA / 快捷键 ---------- */
function ruleTitleWeb(type){ return ({ daily_study:"每日学习提醒", due_review:"到期复习提醒", exam_countdown:"考试倒计时提醒", plan_incomplete:"每日计划未完成提醒" })[type] || type; }
ROUTES.notify = function(){
  const prefs = DB.notifications || defaultNotificationsWeb();
  const wdNames = ["一","二","三","四","五","六","日"];
  const perm = (typeof Notification !== "undefined") ? Notification.permission : "unsupported";
  const permText = perm === "granted" ? "已允许" : (perm === "denied" ? "已拒绝（可在浏览器站点设置中开启）" : (perm === "unsupported" ? "当前浏览器不支持系统通知，仅使用页面内提醒" : "尚未申请"));
  $view.innerHTML = '<div class="hero"><h2>学习提醒与系统</h2><p>本地通知按星期与时间触发，不联网；页面打开时到点会弹出页面内提醒，授予权限后同时发送系统通知（单文件网页不做 Service Worker 后台推送，关闭页面后不会触发）。</p></div>' +
    '<div class="card"><div class="row"><b>通知权限：' + permText + '</b><span class="grow"></span><button class="btn s p" id="nt-perm">申请通知权限</button><button class="btn s" id="nt-test">立即检查提醒</button></div>' +
      '<div class="hint" style="margin-top:.4rem">修改计划、考试或今日任务后，通知内容会按当前数据实时生成；已完成的计划不会收到「未完成」提醒。</div></div>' +
    (prefs.rules || []).map((r, i) => {
      const hhmm = String(r.hour || 0).padStart(2, "0") + ":" + String(r.minute || 0).padStart(2, "0");
      return '<div class="card"><div class="row"><b>' + ruleTitleWeb(r.type) + '</b><span class="grow"></span><label style="cursor:pointer"><input type="checkbox" data-nrule="' + i + '"' + (r.enabled ? " checked" : "") + '> 启用</label></div>' +
        '<div class="field" style="margin-top:.5rem"><label class="label" for="nt-time-' + i + '">提醒时间</label><input class="input" id="nt-time-' + i + '" type="time" data-ntime="' + i + '" value="' + hhmm + '"></div>' +
        '<div class="field" style="margin-top:.4rem"><div class="label">重复星期</div><div class="row" style="gap:.35rem;flex-wrap:wrap;margin-top:.3rem">' +
          [1,2,3,4,5,6,7].map(d => '<button class="chip ' + ((r.weekdays || []).includes(d) ? "on" : "") + '" data-nwd="' + i + ':' + d + '">周' + wdNames[d-1] + '</button>').join("") + '</div></div></div>';
    }).join("") +
    '<div class="card"><div class="label">安装为应用（PWA）</div><div class="row" style="gap:.5rem;margin-top:.4rem;flex-wrap:wrap"><button class="btn s p" id="nt-install"' + (INSTALL_PROMPT ? "" : " disabled") + '>' + (INSTALL_PROMPT ? "安装到主屏幕" : "当前浏览器未提供自动安装") + '</button></div>' +
      '<div class="hint" style="margin-top:.4rem">已注入内联 manifest（名称/主题色/图标）。Chrome / Edge 可在地址栏或菜单选择「安装应用」；Safari 可「添加到主屏幕」。单文件离线应用不支持后台推送与 Service Worker 缓存，数据保存在本机浏览器存储中，请定期做完整备份。</div></div>' +
    '<div class="card"><div class="label">键盘快捷键</div><div class="hint" style="line-height:1.9">⌘/Ctrl + F：搜索题库（输入框内不拦截）<br>⌘/Ctrl + N：智能组卷<br>⌘/Ctrl + Enter：交卷 / 完成（答题中）<br>⌘/Ctrl + ← / →：上一题 / 下一题（答题中）<br>⌘/Ctrl + 1 / 2 / 3 / 4：首页 / 搜索 / 错题集 / 学习报告<br>方向键 ↑ ↓：选择题移动焦点；空格：选择当前焦点选项（答题中）<br>Esc：关闭弹窗 / 退出当前操作</div></div>' +
    '<div class="card"><div class="label">多标签页</div><div class="hint">同一浏览器打开多个标签页时，通过 BroadcastChannel 与 storage 事件同步题库与学习数据；答题进行中会暂缓同步，交卷后自动应用其他标签页的更新。</div></div>';
  const permBtn = document.getElementById("nt-perm"); if(permBtn) permBtn.onclick = async () => {
    const r = await requestNotificationPermissionWeb();
    toast(r === "granted" ? "已允许通知" : (r === "denied" ? "通知权限被拒绝" : "当前环境不支持系统通知"), r === "granted" ? "ok" : "warn");
    ROUTES.notify();
  };
  const testBtn = document.getElementById("nt-test"); if(testBtn) testBtn.onclick = async () => {
    const fired = firedNotificationsWeb(); const now = Date.now();
    for(const r of (DB.notifications.rules || [])){ if(r.enabled) fired[localDayKey(now) + "|" + r.id] = 0; }
    saveFiredNotificationsWeb(fired);
    await checkNotificationsWeb(); toast("已按当前时间检查启用的提醒（无匹配时间的提醒不会被触发）","ok");
  };
  $view.querySelectorAll("[data-nrule]").forEach(el => el.onchange = () => {
    const i = +el.dataset.nrule; DB.notifications.rules[i].enabled = el.checked; DB.notifications.updatedAt = isoNow(); saveDB(true); scheduleNotificationsWeb();
    if(el.checked && typeof Notification !== "undefined" && Notification.permission === "default"){ requestNotificationPermissionWeb().then(() => ROUTES.notify()); }
  });
  $view.querySelectorAll("[data-ntime]").forEach(el => el.onchange = () => {
    const i = +el.dataset.ntime; const p = String(el.value || "08:00").split(":");
    DB.notifications.rules[i].hour = Math.min(23, Math.max(0, +p[0] || 0));
    DB.notifications.rules[i].minute = Math.min(59, Math.max(0, +p[1] || 0));
    DB.notifications.updatedAt = isoNow(); saveDB(true); scheduleNotificationsWeb();
  });
  $view.querySelectorAll("[data-nwd]").forEach(el => el.onclick = () => {
    const parts = el.dataset.nwd.split(":"); const i = +parts[0], d = +parts[1];
    const r = DB.notifications.rules[i]; let w = (r.weekdays || []).slice();
    if(w.includes(d)) w = w.filter(x => x !== d); else w.push(d);
    if(!w.length) w = [1,2,3,4,5,6,7];
    r.weekdays = w.sort(); DB.notifications.updatedAt = isoNow(); saveDB(true); ROUTES.notify();
  });
  const inst = document.getElementById("nt-install"); if(inst) inst.onclick = async () => {
    if(!INSTALL_PROMPT){ toast("请使用浏览器菜单的「安装应用 / 添加到主屏幕」","warn"); return; }
    try{ INSTALL_PROMPT.prompt(); const res = await INSTALL_PROMPT.userChoice; toast(res && res.outcome === "accepted" ? "已开始安装" : "已取消安装","ok"); }catch(e){ toast("安装提示不可用","warn"); }
    INSTALL_PROMPT = null; ROUTES.notify();
  };
};

/* ========== 18. 初始化 / 路由 / 续考 ========== */
let HASH_LOCK = false;
function syncHash(){
  const p = CUR.params || {};
  const qs = Object.keys(p).filter(k => p[k] !== undefined && p[k] !== null && p[k] !== "").map(k => k + "=" + encodeURIComponent(p[k])).join("&");
  const h = "#/" + CUR.route + (qs ? "?" + qs : "");
  if(location.hash !== h){
    /* replaceState 不触发 hashchange，因此只在真正回退到 location.hash 赋值时才上锁，
       否则 HASH_LOCK 会一直为真并吞掉下一次用户的前进/后退导航 */
    try{ history.replaceState(null,"",h) }
    catch(e){ HASH_LOCK = true; location.hash = h }
  }
}
function readHash(){
  const h = (location.hash || "").replace(/^#\/?/,"");
  if(!h) return null;
  const [route, q] = h.split("?");
  const params = {};
  if(q) q.split("&").forEach(kv => { const [k,v] = kv.split("="); if(k) params[k] = decodeURIComponent(v || "") });
  if(!ROUTES[route]) return null;
  return { route, params };
}
function bindGlobal(){
  document.querySelectorAll("[data-nav]").forEach(b => {
    const go2 = () => go(b.dataset.nav);
    b.onclick = go2;
    if(b.getAttribute("tabindex") === "0") b.onkeydown = e => { if(e.key === "Enter") go2() };
  });
  document.getElementById("btn-theme").onclick = cycleTheme;
  const bh = document.getElementById("btn-help");
  if(bh) bh.onclick = showFormatHelp;
  window.addEventListener("hashchange", () => {
    if(HASH_LOCK){ HASH_LOCK = false; return }
    const r = readHash();
    if(r && !(r.route === "quiz")){ CUR = r; render(); window.scrollTo({top:0}) }
  });
  window.addEventListener("beforeunload", e => {
    if(Quiz.active && Quiz.s && Quiz.s.mode === "exam" && !Quiz.s.submitted){
      Quiz.saveDraft();
      e.preventDefault(); e.returnValue = "";
      return "";
    }
  });
  document.addEventListener("keydown", e => { if(e.key === "Escape") closeDrawer() });
}
function resumeDraft(){
  const d = Quiz.getDraft();
  if(!d || d.submitted) return false;
  if(!d.questions || !d.questions.length) { Quiz.clearDraft(); return false }
  if(d.mode !== "exam" || cfg("exam.resumeEnabled") === false){
    if(d.mode !== "exam") Quiz.clearDraft();
    return false;
  }
  const remain = d.endAt ? Math.round((d.endAt - Date.now())/1000) : 0;
  if(d.endAt && remain <= 0){
    modal({ title:"考试已结束", closeOnBg:false,
      body:'<div class="alert warn"><span class="ai">⏰</span><div>检测到未完成的考试「<b>' + esc(d.title) + '</b>」，倒计时已归零，系统已按保存的答案自动交卷。</div></div>',
      footer:'<button class="btn p" id="ok">查看成绩</button>',
      onMount(root, close){
        root.querySelector("#ok").onclick = () => {
          Quiz.s = Object.assign({ submitted:false }, d);
          Quiz.active = true;
          close();
          Quiz.submit({ auto:true, reason:"倒计时归零（断点续考自动交卷）" });
        };
      } });
    return true;
  }
  modal({ title:"检测到未完成的考试", closeOnBg:false,
    body:'<div class="alert pr"><span class="ai">📝</span><div>「<b>' + esc(d.title) + '</b>」还有未完成的作答，剩余时间 <b>' + fmtDur(Math.max(0,remain)) + '</b>，已答 <b>' +
      Object.keys(d.answers||{}).filter(k => { const a=d.answers[k]; return Array.isArray(a)?a.some(x=>String(x??"").trim()!==""):String(a??"").trim()!=="" }).length + '</b> / ' + d.questions.length + ' 题。</div></div>',
    footer:'<button class="btn d" id="give">放弃并清空</button><button class="btn g" id="submit-now">立即交卷</button><button class="btn p" id="cont">继续考试</button>',
    onMount(root, close){
      const restore = () => {
        Quiz.s = Object.assign({ submitted:false, instantRes:d.instantRes||{}, locked:d.locked||{}, flags:d.flags||{}, answers:d.answers||{} }, d);
        Quiz.active = true;
        go("quiz"); Quiz.mountGuards(); Quiz.startTimer();
      };
      root.querySelector("#cont").onclick = () => { close(); restore() };
      root.querySelector("#submit-now").onclick = () => { close(); restore(); setTimeout(() => Quiz.submit({ auto:true, reason:"断点续考后手动交卷" }), 300) };
      root.querySelector("#give").onclick = () => { Quiz.clearDraft(); close(); toast("已放弃该场考试","warn"); go("home") };
    } });
  return true;
}
function showWelcome(){
  modal({
    title:"👋 欢迎使用智阅题库", wide:true,
    body:'<p style="margin:0 0 .7rem;font-size:.92rem;line-height:1.8">这是一个<b>纯前端、无需联网</b>的自动批改刷题系统，所有数据保存在你自己的浏览器里。三步开始：</p>' +
      '<ol style="font-size:.9rem;line-height:2.1;padding-left:1.2rem;margin:0 0 .8rem">' +
      '<li><b>导入题目</b>：上传 JSON / CSV 文件、粘贴文本，或点「载入示例题库」先体验。</li>' +
      '<li><b>选题作答</b>：练习模式即时判分看解析；考试模式倒计时 + 防作弊，交卷后统一批改。</li>' +
      '<li><b>错题巩固</b>：答错自动进错题集，可随时重做、手动添加、标记已掌握。</li></ol>' +
      '<div class="alert info"><span class="ai">💡</span><div>题目格式规范已存入 AI 记忆。以后把题目（截图 / 文档 / 文本）发给 AI，说一句「按自动批改网页的格式转换」，就能拿到可直接导入的 JSON 或 CSV。</div></div>',
    footer:'<button class="btn g" data-close>稍后再说</button><button class="btn" id="w-demo">✨ 载入示例题库</button><button class="btn p" id="w-fmt">📖 查看格式说明</button>',
    onMount(root, close){
      root.querySelector("#w-demo").onclick = () => { close(); loadDemo() };
      root.querySelector("#w-fmt").onclick = () => { close(); showFormatHelp() };
    }
  });
}
async function init(){
  loadDB();
  applyTheme();
  bindGlobal();
  try{ await initV16(); }catch(e){}
  const h = readHash();
  if(h && h.route !== "quiz"){ CUR = h } else { CUR = { route:"home", params:{} } }
  syncHash();
  render();
  const resumed = resumeDraft();
  if(!resumed && !DB.papers.length && !DB.wrong.length && !store.get("zhiyue_welcomed")){
    store.set("zhiyue_welcomed","1");
    setTimeout(showWelcome, 500);
  }
  serverSyncKickoff();
}
if(document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
else init();
window.go = go;
window.__DB = () => DB;

