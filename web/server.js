"use strict";
/*
 * 智阅题库网站后端（Node.js 20，零依赖）：
 * 1. 托管 public/ 下的前端静态文件（index.html / styles.css / app.js）
 * 2. /api/webdav 同源转发：代浏览器向 WebDAV 服务器发起 MKCOL / PUT / GET / PROPFIND 等请求，
 *    避免浏览器跨域（CORS）拦截，使网页版 WebDAV 云同步可以正常使用。
 */
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const { URL } = require("node:url");

const PORT = Number(process.env.PORT) || 8000;
const HOST = "0.0.0.0";
const PUBLIC_DIR = path.join(__dirname, "public");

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

// 转发到 WebDAV 服务器时不透传的请求头（逐跳头 / 浏览器上下文头）
const SKIP_REQ_HEADERS = new Set([
  "host", "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
  "te", "trailer", "transfer-encoding", "upgrade", "content-length", "accept-encoding",
  "origin", "referer", "cookie", "accept-language",
  "authorization", "x-dav-authorization",
  "sec-fetch-site", "sec-fetch-mode", "sec-fetch-dest", "sec-fetch-user",
  "sec-ch-ua", "sec-ch-ua-mobile", "sec-ch-ua-platform"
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

async function handleWebdav(req, res, urlObj) {
  const target = urlObj.searchParams.get("url") || "";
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
  const method = String(req.method || "GET").toUpperCase();
  if (!DAV_METHODS.has(method)) {
    sendJson(res, 405, { error: "不支持的 WebDAV 方法：" + method });
    return;
  }

  let body = null;
  try {
    body = await readBody(req);
  } catch (e) {
    sendJson(res, e.code === "BODY_TOO_LARGE" ? 413 : 400, { error: e.message });
    return;
  }

  const headers = {};
  for (const [key, value] of Object.entries(req.headers)) {
    if (value === undefined) continue;
    if (SKIP_REQ_HEADERS.has(key)) continue;
    headers[key] = Array.isArray(value) ? value.join(", ") : value;
  }
  headers["accept-encoding"] = "identity";
  // WebDAV 凭据由前端通过 X-Dav-Authorization 传入，避免站点网关把它当成自己的 Authorization 头
  const davAuth = req.headers["x-dav-authorization"] || req.headers["authorization"];
  if (davAuth) headers["authorization"] = Array.isArray(davAuth) ? davAuth.join(", ") : davAuth;

  try {
    const upstream = await fetchFollowingRedirects(targetUrl.href, { method, headers, body });
    console.log("[webdav]", method, "host=" + targetUrl.host, "status=" + upstream.status);
    const out = {
      "Cache-Control": "no-store",
      "Content-Length": String(upstream.body.length)
    };
    for (const name of KEEP_RES_HEADERS) {
      const value = upstream.headers.get(name);
      if (value) out[name] = value;
    }
    res.writeHead(upstream.status, out);
    res.end(method === "HEAD" ? undefined : upstream.body);
  } catch (e) {
    console.error("[webdav]", method, "host=" + targetUrl.host, "error=" + (e && e.message ? e.message : String(e)));
    sendJson(res, 502, { error: "连接 WebDAV 服务器失败：" + (e && e.message ? e.message : String(e)) });
  }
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
    sendJson(res, 200, { ok: true, service: "zhiyue-tiku-web", webdavProxy: true });
    return;
  }
  if (pathname === "/api/webdav") {
    handleWebdav(req, res, urlObj).catch((e) => {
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
