#!/usr/bin/env node
// Minimal Chrome DevTools Protocol driver for PA-23 isolated-host verification.
// Usage: node cdp_driver.mjs <cdpPort> <steps.json>
// The Chrome instance is started by verify_isolated_host.py with a temporary profile,
// --use-mock-keychain, --password-store=basic, and --no-proxy-server.
import fs from "node:fs";

const cdpPort = process.argv[2];
const specPath = process.argv[3];
const steps = JSON.parse(fs.readFileSync(specPath, "utf8"));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function newPage() {
  const res = await fetch(`http://127.0.0.1:${cdpPort}/json/new?about:blank`, { method: "PUT" });
  if (!res.ok) throw new Error(`new page: ${res.status} ${await res.text()}`);
  return res.json();
}

class CDP {
  constructor(wsUrl) {
    this.id = 0;
    this.pending = new Map();
    this.ws = new WebSocket(wsUrl);
    this.ready = new Promise((resolve, reject) => {
      this.ws.addEventListener("open", () => resolve());
      this.ws.addEventListener("error", () => reject(new Error("CDP websocket error")));
    });
    this.ws.addEventListener("message", (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(JSON.stringify(msg.error)));
        else resolve(msg.result);
      }
    });
  }
  async send(method, params = {}) {
    await this.ready;
    const id = ++this.id;
    const p = new Promise((resolve, reject) => {
      const t = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error("CDP timeout: " + method));
      }, 20000);
      this.pending.set(id, {
        resolve: (v) => { clearTimeout(t); resolve(v); },
        reject: (e) => { clearTimeout(t); reject(e); },
      });
    });
    this.ws.send(JSON.stringify({ id, method, params }));
    return p;
  }
  close() { this.ws.close(); }
}

async function evalExpr(cdp, expr) {
  const r = await cdp.send("Runtime.evaluate", {
    expression: expr, awaitPromise: true, returnByValue: true,
  });
  if (r.exceptionDetails) throw new Error("eval exception: " + JSON.stringify(r.exceptionDetails));
  return r.result.value;
}

async function bodyText(cdp) {
  return await evalExpr(cdp, "document.body ? document.body.innerText : ''");
}

async function waitText(cdp, text, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if ((await bodyText(cdp)).includes(text)) return true;
    await sleep(150);
  }
  return false;
}

async function waitUrl(cdp, contains, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  let href = "";
  while (Date.now() < deadline) {
    href = await evalExpr(cdp, "location.href");
    if (href.includes(contains)) return { ok: true, href };
    await sleep(150);
  }
  return { ok: false, href };
}

async function waitNoText(cdp, text, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const has = await evalExpr(cdp, `document.body ? document.body.innerText.includes(${JSON.stringify(text)}) : false`);
    if (!has) return true;
    await sleep(100);
  }
  return false;
}

async function waitOverviewCard(cdp, cardText, timeoutMs, cardHref) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const r = await evalExpr(cdp, `(() => {
      if (!location.pathname.startsWith('/overview')) return null;
      const hrefWant = ${JSON.stringify(cardHref || "")};
      const a = Array.from(document.querySelectorAll('a')).find(a => {
        const href = a.getAttribute('href') || '';
        if (hrefWant && !href.includes(hrefWant)) return false;
        return (a.innerText || '').includes(${JSON.stringify(cardText)});
      });
      if (!a) return null;
      const rect = a.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return null;
      return {text: (a.innerText || '').slice(0, 4000)};
    })()`);
    if (r && r.text) return r;
    await sleep(150);
  }
  return null;
}

async function armHarness(cdp, markerText) {
  return await evalExpr(cdp, `(() => {
    const marker = ${JSON.stringify(markerText)};
    window.__pa23Result = null;
    window.__pa23Start = null;
    if (window.__pa23Poll) clearInterval(window.__pa23Poll);
    if (window.__pa23ClickHandler) document.removeEventListener('click', window.__pa23ClickHandler, true);
    window.__pa23ClickHandler = () => {
      if (window.__pa23Start === null) window.__pa23Start = performance.now();
    };
    document.addEventListener('click', window.__pa23ClickHandler, true);
    window.__pa23Poll = setInterval(() => {
      if (window.__pa23Start === null || window.__pa23Result !== null) return;
      const all = document.querySelectorAll('*');
      for (const el of all) {
        const t = el.innerText || '';
        if (!t.includes(marker)) continue;
        const rect = el.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          window.__pa23Result = performance.now() - window.__pa23Start;
          clearInterval(window.__pa23Poll);
          document.removeEventListener('click', window.__pa23ClickHandler, true);
          break;
        }
      }
    }, 5);
    return true;
  })()`);
}

async function disarmHarness(cdp) {
  await evalExpr(cdp, `(() => {
    if (window.__pa23Poll) clearInterval(window.__pa23Poll);
    if (window.__pa23ClickHandler) document.removeEventListener('click', window.__pa23ClickHandler, true);
    window.__pa23Result = null;
    window.__pa23Start = null;
    return true;
  })()`);
}

async function resetToOverview(cdp, cardText, cardHref, markerText) {
  const url = await evalExpr(cdp, "location.origin + '/overview'");
  await cdp.send("Page.navigate", { url });
  await sleep(400);
  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    const ready = await evalExpr(cdp, "document.readyState === 'complete'");
    if (ready) break;
    await sleep(100);
  }
  const card = await waitOverviewCard(cdp, cardText, 15000, cardHref);
  if (!card) return false;
  await sleep(150);
  return await waitNoText(cdp, markerText, 5000);
}

async function locateCardAnchor(cdp, cardText, cardHref) {
  return await evalExpr(cdp, `(() => {
    const hrefWant = ${JSON.stringify(cardHref)};
    const a = Array.from(document.querySelectorAll('a')).find(a => {
      const href = a.getAttribute('href') || '';
      if (hrefWant && !href.includes(hrefWant)) return false;
      return (a.innerText || '').includes(${JSON.stringify(cardText)});
    });
    if (!a) return {error: 'not_found'};
    a.scrollIntoView({block: 'center', behavior: 'instant'});
    const r = a.getBoundingClientRect();
    const x = r.x + r.width / 2;
    const y = r.y + r.height / 2;
    const hit = document.elementFromPoint(x, y);
    const covered = !(hit && (hit === a || a.contains(hit)));
    return {x, y, w: r.width, h: r.height, covered,
            hit: hit ? hit.tagName + ':' + (hit.innerText || '').slice(0, 40) : null};
  })()`);
}

async function perfOpenCard(cdp, step) {
  const cardText = step.cardText;
  const cardHref = step.cardHref || "";
  const markerText = step.markerText;
  const warmups = step.warmups ?? 5;
  const runs = step.runs ?? 30;
  const timeoutMs = step.timeoutMs ?? 5000;
  const samples = [];
  const raw = [];
  const warmupFailures = [];
  let failures = 0;
  const total = warmups + runs;
  for (let i = 0; i < total; i++) {
    const card = await waitOverviewCard(cdp, cardText, 15000, cardHref);
    const markerAbsent = card ? await waitNoText(cdp, markerText, 5000) : false;
    let reason = null;
    if (!card) reason = "card_not_visible";
    else if (!markerAbsent) reason = "marker_present_before_click";
    let ms = timeoutMs;
    if (!reason) {
      await evalExpr(cdp, "document.readyState === 'complete'");
      await sleep(150);
      // Locate the card anchor, scroll instantly, and wait until a hit test lands on the anchor.
      let rect = null;
      const locateDeadline = Date.now() + 2500;
      while (Date.now() < locateDeadline) {
        const candidate = await locateCardAnchor(cdp, cardText, cardHref);
        if (candidate && !candidate.error && candidate.w > 0 && candidate.h > 0 && !candidate.covered) {
          rect = candidate;
          break;
        }
        await sleep(100);
      }
      if (!rect) {
        reason = "no_clickable_rect";
      } else {
        await armHarness(cdp, markerText);
        await sleep(30);
        await cdp.send("Input.dispatchMouseEvent", { type: "mouseMoved", x: rect.x, y: rect.y });
        await cdp.send("Input.dispatchMouseEvent", { type: "mousePressed", x: rect.x, y: rect.y, button: "left", clickCount: 1 });
        await cdp.send("Input.dispatchMouseEvent", { type: "mouseReleased", x: rect.x, y: rect.y, button: "left", clickCount: 1 });
        let result = null;
        const deadline = Date.now() + timeoutMs;
        while (Date.now() < deadline) {
          const r = await evalExpr(cdp, "window.__pa23Result === null ? null : window.__pa23Result");
          if (typeof r === "number") { result = r; break; }
          await sleep(5);
        }
        await disarmHarness(cdp);
        if (result === null) reason = "timeout";
        else ms = result;
      }
    }
    if (reason) {
      failures++;
      if (i >= warmups) {
        samples.push(timeoutMs);
        raw.push({ run: i - warmups + 1, ms: timeoutMs, failure: reason });
      } else {
        warmupFailures.push({ warmup: i + 1, failure: reason });
      }
    } else if (i >= warmups) {
      samples.push(ms);
      raw.push({ run: i - warmups + 1, ms: Math.round(ms * 100) / 100, failure: null });
    }
    if (i < total - 1) {
      const ready = await resetToOverview(cdp, cardText, cardHref, markerText);
      if (!ready) {
        failures++;
        warmupFailures.push({ warmup: i + 1, failure: "overview_reset_failed" });
      }
    }
  }
  const sorted = [...samples].sort((a, b) => a - b);
  const p95Index = Math.min(sorted.length - 1, Math.ceil(0.95 * sorted.length) - 1);
  const medianIndex = Math.floor(sorted.length / 2);
  return {
    op: "perfOpenCard",
    warmups,
    runs,
    method: "real CDP mouse click on Overview card anchor -> visible page marker (fresh navigation to Overview before each run)",
    failures,
    warmupFailures,
    raw,
    samples: samples.map((v) => Math.round(v * 100) / 100),
    min_ms: Math.round(sorted[0] * 100) / 100,
    median_ms: Math.round(sorted[medianIndex] * 100) / 100,
    p95_ms: Math.round(sorted[p95Index] * 100) / 100,
    max_ms: Math.round(sorted[sorted.length - 1] * 100) / 100,
    p95_index_1based: p95Index + 1,
    threshold_ms: step.thresholdMs ?? 500,
  };
}

async function readCardText(cdp, cardHref, containsText) {
  return await evalExpr(cdp, `(() => {
    const hrefWant = ${JSON.stringify(cardHref)};
    const wanted = ${JSON.stringify(containsText || "")};
    const a = Array.from(document.querySelectorAll('a')).find(a => (a.getAttribute('href') || '').includes(hrefWant));
    if (!a) return '';
    let el = a;
    for (let i = 0; i < 7 && el; i++) {
      const t = el.innerText || '';
      if (!wanted || t.includes(wanted)) return t;
      el = el.parentElement;
    }
    return a.innerText || '';
  })()`);
}

async function clickCard(cdp, cardHref) {
  return await evalExpr(cdp, `(() => {
    const hrefWant = ${JSON.stringify(cardHref)};
    const a = Array.from(document.querySelectorAll('a')).find(a => (a.getAttribute('href') || '').includes(hrefWant));
    if (!a) return {clicked: false};
    a.click();
    return {clicked: true, tag: a.tagName, href: a.getAttribute('href') || ''};
  })()`);
}

async function clickText(cdp, text) {
  const expr = `(() => {
    const wanted = ${JSON.stringify(text)};
    const all = Array.from(document.querySelectorAll('a,button,[role="button"],div,span,h1,h2,h3'));
    const matches = all.filter(el => {
      const t = (el.innerText || el.textContent || '').trim();
      return t === wanted || t.includes(wanted);
    });
    matches.sort((a, b) => (a.innerText || '').length - (b.innerText || '').length);
    for (const el of matches) {
      let target = el;
      for (let i = 0; i < 4 && target; i++) {
        if (target.tagName === 'A' || target.tagName === 'BUTTON' || target.getAttribute('role') === 'button') break;
        target = target.parentElement;
      }
      if (target) { target.click(); return {clicked: true, tag: target.tagName}; }
    }
    return {clicked: false};
  })()`;
  return await evalExpr(cdp, expr);
}

async function sidebarLinks(cdp) {
  return await evalExpr(cdp, `(() => {
    const roots = Array.from(document.querySelectorAll('nav, aside, [role="navigation"], [class*="sidebar"], [data-sidebar]'));
    const rows = [];
    const seen = new Set();
    for (const root of roots) {
      for (const a of root.querySelectorAll('a')) {
        const href = a.getAttribute('href') || '';
        const text = (a.innerText || a.textContent || '').replace(/\\s+/g, ' ').trim();
        const key = href + '|' + text;
        if (seen.has(key)) continue;
        seen.add(key);
        rows.push({href, text});
      }
    }
    return rows;
  })()`);
}

async function main() {
  const page = await newPage();
  const cdp = new CDP(page.webSocketDebuggerUrl);
  await cdp.send("Page.enable");
  await cdp.send("Runtime.enable");
  const out = { results: [] };
  for (const step of steps) {
    const op = step.op;
    if (op === "navigate") {
      await cdp.send("Page.navigate", { url: step.url });
      await sleep(step.waitMs ?? 1200);
      out.results.push({ op, url: await evalExpr(cdp, "location.href") });
    } else if (op === "waitText") {
      const found = await waitText(cdp, step.text, step.timeoutMs ?? 20000);
      out.results.push({ op, text: step.text, found, href: await evalExpr(cdp, "location.href") });
      if (!found && step.optional !== true) { out.failed = true; break; }
    } else if (op === "waitUrl") {
      const r = await waitUrl(cdp, step.contains, step.timeoutMs ?? 10000);
      out.results.push({ op, contains: step.contains, ...r });
      if (!r.ok && step.optional !== true) { out.failed = true; break; }
    } else if (op === "waitOverviewCard") {
      const r = await waitOverviewCard(cdp, step.cardText, step.timeoutMs ?? 15000, step.cardHref || "");
      out.results.push({ op, cardText: step.cardText, found: !!r, cardTextSeen: r ? r.text : "" });
      if (!r && step.optional !== true) { out.failed = true; break; }
    } else if (op === "clickText") {
      const res = await clickText(cdp, step.text);
      await sleep(step.waitMs ?? 1200);
      out.results.push({ op, ...res, href: await evalExpr(cdp, "location.href") });
      if (!res.clicked && step.optional !== true) { out.failed = true; break; }
    } else if (op === "readCardText") {
      const cardText = await readCardText(cdp, step.cardHref, step.contains || "");
      out.results.push({ op, cardText });
      if (!cardText && step.optional !== true) { out.failed = true; break; }
    } else if (op === "clickCard") {
      const res = await clickCard(cdp, step.cardHref);
      await sleep(step.waitMs ?? 1200);
      out.results.push({ op, ...res, href: await evalExpr(cdp, "location.href") });
      if (!res.clicked && step.optional !== true) { out.failed = true; break; }
    } else if (op === "eval") {
      out.results.push({ op, name: step.name, value: await evalExpr(cdp, step.expr) });
    } else if (op === "containsTexts") {
      const body = await bodyText(cdp);
      const value = {};
      for (const [key, text] of Object.entries(step.texts || {})) value[key] = body.includes(text);
      out.results.push({ op, name: step.name, value });
    } else if (op === "sidebarLinks") {
      out.results.push({ op, name: step.name, value: await sidebarLinks(cdp) });
    } else if (op === "text") {
      out.results.push({ op, name: step.name, text: await bodyText(cdp) });
    } else if (op === "screenshot") {
      const shot = await cdp.send("Page.captureScreenshot", { format: "png" });
      fs.mkdirSync(new URL(".", "file://" + step.path).pathname, { recursive: true });
      fs.writeFileSync(step.path, Buffer.from(shot.data, "base64"));
      out.results.push({ op, path: step.path });
    } else if (op === "sleep") {
      await sleep(step.ms);
      out.results.push({ op, ms: step.ms });
    } else if (op === "perfOpenCard") {
      const r = await perfOpenCard(cdp, step);
      out.results.push(r);
      if (r.failures > 0 || r.p95_ms > (step.thresholdMs ?? 500)) out.failed = true;
      if (out.failed && step.optional !== true) break;
    } else {
      throw new Error("unknown op " + op);
    }
  }
  out.href = await evalExpr(cdp, "location.href");
  out.text = await bodyText(cdp);
  cdp.close();
  console.log(JSON.stringify(out, null, 2));
  process.exit(out.failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(2); });
