#!/usr/bin/env node
// 1.6.1 自动化校验：检查网页单文件内联脚本语法，并对关键纯函数跑回归断言。
// 运行：node tools/verify-web.mjs
import fs from "node:fs";
import vm from "node:vm";

const html = fs.readFileSync(new URL("../自动批改网页.html", import.meta.url), "utf8");
const scripts = [...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)].map(m => m[1]);
if (!scripts.length) fail("未找到内联脚本");
const code = scripts.join("\n");
try {
  new vm.Script(code, { filename: "自动批改网页.html" });
} catch (e) {
  fail("内联脚本语法错误：" + e.message);
}

// 从脚本中截取指定函数（按大括号配对），放进沙箱单独执行。
function extractFunction(src, name) {
  const re = new RegExp("(?:async\\s+)?function\\s+" + name + "\\s*\\(");
  const m = re.exec(src);
  if (!m) fail("找不到函数 " + name);
  let i = src.indexOf("{", m.index);
  if (i < 0) fail("函数体缺失 " + name);
  let depth = 0, inStr = null, esc = false, inLine = false, inBlock = false;
  for (let j = i; j < src.length; j++) {
    const ch = src[j], nx = src[j + 1];
    if (inLine) { if (ch === "\n") inLine = false; continue; }
    if (inBlock) { if (ch === "*" && nx === "/") { inBlock = false; j++; } continue; }
    if (inStr) {
      if (esc) { esc = false; continue; }
      if (ch === "\\") { esc = true; continue; }
      if (inStr === "`" && ch === "$" && nx === "{") { depth++; j++; continue; }
      if (ch === inStr) inStr = null;
      continue;
    }
    if (ch === "/" && nx === "/") { inLine = true; j++; continue; }
    if (ch === "/" && nx === "*") { inBlock = true; j++; continue; }
    if (ch === "'" || ch === '"' || ch === "`") { inStr = ch; continue; }
    if (ch === "{") depth++;
    else if (ch === "}") { depth--; if (depth === 0) return src.slice(m.index, j + 1); }
  }
  fail("函数体未闭合 " + name);
}

function makeContext(names, extra = "") {
  const sandbox = { console };
  const src = names.map(n => extractFunction(code, n)).join("\n\n") + "\n" + extra;
  vm.createContext(sandbox);
  vm.runInContext(src, sandbox, { filename: "verify-web-functions.js" });
  return sandbox;
}

let passed = 0;
function check(name, cond) {
  if (!cond) fail(name);
  passed++;
  console.log("  ✓ " + name);
}
function fail(msg) {
  console.error("FAIL: " + msg);
  process.exit(1);
}

console.log("1. 语法校验通过（" + scripts.length + " 段脚本）");

console.log("2. CSV 引号校验");
{
  const ctx = makeContext(["csvSplit"]);
  check("正常 CSV 解析", JSON.stringify(ctx.csvSplit('a,b\n1,2', ",")) === JSON.stringify([["a","b"],["1","2"]]));
  let threw = false;
  try { ctx.csvSplit('a,b\n"1,2', ","); } catch (e) { threw = true; }
  check("未闭合引号抛错", threw);
}

console.log("3. 数值 / 判定 / JSON 提取");
{
  const ctx = makeContext(["toNum", "parseAIVerdict", "extractJSONObjectWeb"]);
  check("toNum 无穷回退", ctx.toNum("Infinity", 5) === 5);
  check("toNum 科学计数法", ctx.toNum("1e3", 5) === 1000);
  const v1 = ctx.parseAIVerdict("判定：不对\n得分：-2\n理由：算错了", 5);
  check("判定：不对 -> 错误", v1 && v1.correct === false && v1.score === 0);
  const v2 = ctx.parseAIVerdict("判定：正确\n得分：1e2\n理由：对", 10);
  check("科学计数分并夹紧", v2 && v2.correct === true && v2.score === 10);
  const obj = ctx.extractJSONObjectWeb('说明 {示例} 然后 {"a": {"b": 1}, "c": "}"} 结束');
  check("JSON 对象提取容忍前文代码示例", obj && obj.a && obj.a.b === 1 && obj.c === "}");
}

console.log("4. 编程题型与合并/同步关键修复静态检查");
{
  const ctx = makeContext(["normType"], 'const TYPE_ALIAS = { "编程题":"programming", "programming":"programming" };');
  check("编程题题型归一", ctx.normType("编程题", false) === "programming");
  check("编程题英文归一", ctx.normType("programming", false) === "programming");
  check("会话 key 带 paperId", /function aiChatKey\(q,\s*paperId\)/.test(code));
  check("云同步启用守卫", /async function syncUpload\(manual\)\{\s*if\(!cfg\("sync\.enabled"\)\)/.test(code));
  check("同 ID 试卷按更新时间更新", /JSON\.stringify\(m\)|Object\.assign\(loc, rp\)/.test(code));
  check("损坏库另存备份", /broken\.\s*\+ Date\.now|KEY\.db \+ "\.broken\."/.test(code));
  check("AI 会话不再静默裁剪", !/slice\(-AI_CHAT_MAX_MSGS\)/.test(code));
  check("记录不再只保留 60 条", !/records\.length > 60/.test(code));
}

console.log("\n全部通过（" + passed + " 项断言）");
