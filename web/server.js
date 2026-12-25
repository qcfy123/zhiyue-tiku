"use strict";
/*
 * 智阅题库网站后端（Node.js 20，零依赖）：
 * 1. 托管 public/ 下的前端静态文件（index.html / styles.css / app.js）
 * 2. /api/store/* 网站后端存储：把题库 / 错题 / 学习数据等 JSON 文件保存在本站后端
 * 3. /api/webdav 同源转发：代浏览器向 WebDAV 服务器发起 MKCOL / PUT / GET / PROPFIND 等请求，
 *    避免浏览器跨域（CORS）拦截，使网页版 WebDAV 云同步可以正常使用。
 */
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const { URL } = require("node:url");

const PORT = Number(process.env.PORT) || 8000;
const HOST = "0.0.0.0";
const PUBLIC_DIR = path.join(__dirname, "public");
// 网站后端数据目录：仅写入运行时临时目录（可用 ZHIYUE_DATA_DIR 指定持久化挂载点）
const DATA_ROOT = path.resolve(process.env.ZHIYUE_DATA_DIR || path.join(process.env.TMPDIR || "/tmp", "zhiyue-tiku-store"));

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".ico": "image/x-icon",
  ".webmanifest": "application/manifest+json",
  ".txt": "text/plain; charset=utf-8"
};

const DAV_METHODS = new Set([
  "GET", "HEAD", "PUT", "DELETE", "OPTIONS",
  "MKCOL", "PROPFIND", "PROPPATCH", "COPY", "MOVE", "LOCK", "UNLOCK"
]);

// WebDAV 转发请求信封中允许透传给上游的请求头
const ALLOWED_DAV_REQUEST_HEADERS = new Set([
  "authorization", "depth", "content-type", "destination", "overwrite",
  "if-match", "if-none-match", "if-modified-since", "if-unmodified-since",
  "range", "lock-token", "timeout", "translate", "brief", "prefer"
]);

// 返回给前端时保留的 WebDAV 响应头
const KEEP_RES_HEADERS = [
  "content-type", "dav", "etag", "last-modified", "www-authenticate",
  "allow", "content-range", "accept-ranges", "retry-after", "ms-author-via"
];

function sendJson(res, status, payload) {
  const body = Buffer.from(JSON.stringify(payload), "utf8");
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": body.length,
    "Cache-Control": "no-store"
  });
  res.end(body);
}

function serveStatic(req, res, pathname) {
  if (req.method !== "GET" && req.method !== "HEAD") {
    sendJson(res, 405, { error: "不支持的请求方法" });
    return;
  }
  let rel;
  try {
    rel = decodeURIComponent(pathname);
  } catch (e) {
    sendJson(res, 400, { error: "无效的路径" });
    return;
  }
  if (rel.includes("\0")) {
    sendJson(res, 400, { error: "无效的路径" });
    return;
  }
  if (rel === "/" || rel === "") rel = "/index.html";
  const filePath = path.resolve(PUBLIC_DIR, "." + rel);
  if (filePath !== PUBLIC_DIR && !filePath.startsWith(PUBLIC_DIR + path.sep)) {
    sendJson(res, 403, { error: "禁止访问" });
    return;
  }
  fs.stat(filePath, (err, st) => {
    if (err || !st.isFile()) {
      sendJson(res, 404, { error: "资源不存在" });
      return;
    }
    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, {
      "Content-Type": MIME[ext] || "application/octet-stream",
      "Content-Length": st.size,
      "Cache-Control": ext === ".html" ? "no-store" : "no-cache"
    });
    if (req.method === "HEAD") {
      res.end();
      return;
    }
    fs.createReadStream(filePath).on("error", () => res.end()).pipe(res);
  });
}

async function readBody(req, limitBytes = 64 * 1024 * 1024) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > limitBytes) {
      const err = new Error("请求体超过大小限制");
      err.code = "BODY_TOO_LARGE";
      throw err;
    }
    chunks.push(chunk);
  }
  return total ? Buffer.concat(chunks) : null;
}

async function fetchFollowingRedirects(startUrl, init) {
  let url = startUrl;
  let { method, headers, body } = init;
  for (let hop = 0; hop < 5; hop++) {
    const resp = await fetch(url, {
      method,
      headers,
      body: method === "GET" || method === "HEAD" ? undefined : body,
      redirect: "manual",
      signal: AbortSignal.timeout(60000)
    });
    if (resp.status >= 300 && resp.status < 400) {
      const loc = resp.headers.get("location");
      if (loc) {
        const next = new URL(loc, url);
        if (next.origin !== new URL(url).origin) delete headers.authorization;
        url = next.href;
        if (resp.status === 303) {
          method = "GET";
          body = null;
        }
        continue;
      }
    }
    const buf = Buffer.from(await resp.arrayBuffer());
    return { status: resp.status, headers: resp.headers, body: buf };
  }
  throw new Error("重定向次数过多");
}

async function handleWebdav(req, res) {
  // 统一用标准 POST + JSON 信封：站点网关会拒绝 MKCOL / PROPFIND 等非标准 HTTP 方法（直接 404）
  if (String(req.method || "").toUpperCase() !== "POST") {
    sendJson(res, 405, { error: "请使用 POST 调用 WebDAV 转发接口" });
    return;
  }
  let payload;
  try {
    const raw = await readBody(req, 64 * 1024 * 1024);
    payload = JSON.parse(raw ? raw.toString("utf8") : "{}");
  } catch (e) {
    sendJson(res, e && e.code === "BODY_TOO_LARGE" ? 413 : 400, { error: "无效的 WebDAV 请求内容" });
    return;
  }
  const target = payload && typeof payload.url === "string" ? payload.url : "";
  let targetUrl;
  try {
    targetUrl = new URL(target);
  } catch (e) {
    sendJson(res, 400, { error: "缺少或无效的 WebDAV 目标地址" });
    return;
  }
  if (targetUrl.protocol !== "http:" && targetUrl.protocol !== "https:") {
    sendJson(res, 400, { error: "WebDAV 地址仅支持 http / https" });
    return;
  }
  const method = String((payload && payload.method) || "GET").toUpperCase();
  if (!DAV_METHODS.has(method)) {
    sendJson(res, 405, { error: "不支持的 WebDAV 方法：" + method });
    return;
  }

  const headers = { "accept-encoding": "identity" };
  const srcHeaders = payload && payload.headers && typeof payload.headers === "object" ? payload.headers : {};
  for (const [key, value] of Object.entries(srcHeaders)) {
    if (value === undefined || value === null) continue;
    const name = String(key).toLowerCase();
    if (!ALLOWED_DAV_REQUEST_HEADERS.has(name)) continue;
    headers[name] = Array.isArray(value) ? value.join(", ") : String(value);
  }
  const bodyText = payload && typeof payload.body === "string" ? payload.body : null;
  const body = bodyText && method !== "GET" && method !== "HEAD" ? Buffer.from(bodyText, "utf8") : null;

  try {
    const upstream = await fetchFollowingRedirects(targetUrl.href, { method, headers, body });
    console.log("[webdav]", method, "host=" + targetUrl.host, "status=" + upstream.status);
    const resHeaders = {};
    for (const name of KEEP_RES_HEADERS) {
      const value = upstream.headers.get(name);
      if (value) resHeaders[name] = value;
    }
    sendJson(res, 200, {
      ok: true,
      status: upstream.status,
      headers: resHeaders,
      body: upstream.body.toString("utf8")
    });
  } catch (e) {
    console.error("[webdav]", method, "host=" + targetUrl.host, "error=" + (e && e.message ? e.message : String(e)));
    sendJson(res, 502, { error: "连接 WebDAV 服务器失败：" + (e && e.message ? e.message : String(e)) });
  }
}

function resolveStorePath(rel) {
  const segs = String(rel || "").split("/").map((s) => s.trim()).filter(Boolean);
  if (segs.some((s) => s === "." || s === ".." || s.includes("\\") || s.includes("\0"))) return null;
  const target = path.resolve(DATA_ROOT, ...segs);
  if (target !== DATA_ROOT && !target.startsWith(DATA_ROOT + path.sep)) return null;
  return { file: target, rel: segs.join("/"), segs };
}

async function handleStore(req, res, op, urlObj) {
  const method = String(req.method || "GET").toUpperCase();
  const parsed = resolveStorePath(urlObj.searchParams.get("path") || "");
  if (!parsed) {
    sendJson(res, 400, { error: "无效的数据路径" });
    return;
  }
  const { file, rel, segs } = parsed;

  if (op === "mkdir") {
    if (method !== "POST") {
      sendJson(res, 405, { error: "不支持的请求方法" });
      return;
    }
    try {
      await fs.promises.mkdir(file, { recursive: true });
      res.writeHead(200, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
      res.end('{"ok":true}');
    } catch (e) {
      sendJson(res, 500, { error: "创建目录失败：" + e.message });
    }
    return;
  }

  if (op === "read") {
    if (method !== "GET" && method !== "HEAD") {
      sendJson(res, 405, { error: "不支持的请求方法" });
      return;
    }
    try {
      const text = await fs.promises.readFile(file, "utf8");
      const body = Buffer.from(text, "utf8");
      res.writeHead(200, {
        "Content-Type": "text/plain; charset=utf-8",
        "Content-Length": body.length,
        "Cache-Control": "no-store"
      });
      res.end(method === "HEAD" ? undefined : body);
    } catch (e) {
      if (e && e.code === "ENOENT") sendJson(res, 404, { error: "数据不存在" });
      else sendJson(res, 500, { error: "读取数据失败：" + (e && e.message ? e.message : String(e)) });
    }
    return;
  }

  if (op === "write") {
    if (method !== "PUT" && method !== "POST") {
      sendJson(res, 405, { error: "不支持的请求方法" });
      return;
    }
    if (!segs.length) {
      sendJson(res, 400, { error: "缺少文件名" });
      return;
    }
    let body = null;
    try {
      body = await readBody(req);
    } catch (e) {
      sendJson(res, e.code === "BODY_TOO_LARGE" ? 413 : 400, { error: e.message });
      return;
    }
    const data = body || Buffer.alloc(0);
    try {
      await fs.promises.mkdir(path.dirname(file), { recursive: true });
      const tmp = file + ".tmp-" + process.pid + "-" + Math.random().toString(36).slice(2, 8);
      try {
        await fs.promises.writeFile(tmp, data);
        await fs.promises.rename(tmp, file);
      } catch (e) {
        try { await fs.promises.rm(tmp, { force: true }); } catch (e2) { /* ignore */ }
        throw e;
      }
      console.log("[store] write path=" + rel + " bytes=" + data.length);
      res.writeHead(200, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
      res.end('{"ok":true}');
    } catch (e) {
      console.error("[store] write path=" + rel + " error=" + (e && e.message ? e.message : String(e)));
      sendJson(res, 500, { error: "写入数据失败：" + (e && e.message ? e.message : String(e)) });
    }
    return;
  }

  if (op === "list") {
    if (method !== "GET") {
      sendJson(res, 405, { error: "不支持的请求方法" });
      return;
    }
    try {
      const entries = await fs.promises.readdir(file, { withFileTypes: true });
      const items = entries
        .filter((ent) => ent.isDirectory() || ent.isFile())
        .map((ent) => ({ name: ent.name, kind: ent.isDirectory() ? "directory" : "file" }))
        .sort((a, b) => a.name.localeCompare(b.name));
      sendJson(res, 200, { items });
    } catch (e) {
      if (e && e.code === "ENOENT") sendJson(res, 200, { items: [] });
      else sendJson(res, 500, { error: "列出目录失败：" + (e && e.message ? e.message : String(e)) });
    }
    return;
  }

  sendJson(res, 404, { error: "接口不存在" });
}

const server = http.createServer((req, res) => {
  let urlObj;
  try {
    urlObj = new URL(req.url || "/", "http://localhost");
  } catch (e) {
    sendJson(res, 400, { error: "无效的请求" });
    return;
  }
  const pathname = urlObj.pathname;
  if (pathname === "/api/health") {
    console.log("[api]", req.method, pathname);
    sendJson(res, 200, { ok: true, service: "zhiyue-tiku-web", webdavProxy: true, store: true });
    return;
  }
  if (pathname.startsWith("/api/store/")) {
    handleStore(req, res, pathname.slice("/api/store/".length), urlObj).catch((e) => {
      if (!res.headersSent) sendJson(res, 500, { error: "后端存储异常：" + (e && e.message ? e.message : String(e)) });
      else res.end();
    });
    return;
  }
  if (pathname === "/api/webdav") {
    handleWebdav(req, res).catch((e) => {
      if (!res.headersSent) sendJson(res, 500, { error: "WebDAV 代理异常：" + (e && e.message ? e.message : String(e)) });
      else res.end();
    });
    return;
  }
  if (pathname.startsWith("/api/")) {
    sendJson(res, 404, { error: "接口不存在" });
    return;
  }
  serveStatic(req, res, pathname);
});

server.listen(PORT, HOST, () => {
  console.log("智阅题库网站已启动：http://" + HOST + ":" + PORT);
});
