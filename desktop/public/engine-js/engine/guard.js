// Keeps YouTube answering. It judges each anonymous visitor by how much that visitor asks for: about forty searches in a
// moment and the same visitor gets "403" (after a wait of up to ten seconds) for a while, while a new visitor is answered
// at once. So background work runs as its own visitor, only a few requests at a time, and a request that is refused or
// gets no answer is sent again as a new visitor.

/** A fresh anonymous visitor id, in the same shape YouTube's own apps make up: { 1: random id, 5: seconds }. */
export function newVisitor(seconds = Math.floor(Date.now() / 1000)) {
  const abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  const bytes = [0x0a, 11];
  for (let i = 0; i < 11; i++) bytes.push(abc.charCodeAt(Math.floor(Math.random() * 64)));
  bytes.push(0x28);
  for (let n = seconds; ; n = Math.floor(n / 128)) { if (n < 128) { bytes.push(n); break; } bytes.push((n % 128) | 128); }
  return encodeURIComponent(btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_"));
}

/** At most `n` at a time, in order. */
export function limiter(n) {
  let busy = 0;
  const queue = [];
  const next = () => { if (busy < n && queue.length) { busy++; queue.shift()(); } };
  return async (fn) => {
    await new Promise((go) => { queue.push(go); next(); });
    try { return await fn(); } finally { busy--; next(); }
  };
}

const CATALOGUE = /\/youtubei\/v1\/(search|browse|next|music\/)/, SEARCH = /\/youtubei\/v1\/search\b/;

/**
 * YouTube sometimes refuses every search for a while (it takes up to ten seconds to say so) and still answers everything else
 * at once. Asking again and again makes that last longer, so for half a minute after a refusal each search is asked only once.
 */
export function restful(now = () => Date.now(), ms = 30e3) {
  let until = 0;
  return { refused: () => { until = now() + ms; }, get resting() { return now() < until; } };
}

/**
 * Wraps a fetch for the catalogue (search, browse, up-next). Every other request passes through untouched.
 * hedge: how long to wait for an answer before asking again as somebody else; the first good answer is used.
 */
export function guarded(doFetch, { parallel = 12, hedge = 3000, rest = null, background = false } = {}) {
  const slots = [limiter(parallel), limiter(parallel)];       // searches wait in a line of their own: refused ones take seconds
  let visitor = null, asked = 0;                              // searches: a new visitor after every 25, and after a refusal
  return async (input, init = {}) => {
    const req = typeof Request !== "undefined" && input instanceof Request ? input : null;
    const url = req ? req.url : String(input);
    if (!CATALOGUE.test(url)) return doFetch(input, init);
    const headers = {};
    new Headers(init.headers || req?.headers || {}).forEach((v, k) => { headers[k] = v; });
    let body = init.body;
    if (body == null && req) body = await req.clone().text();
    if (typeof body !== "string" || headers.authorization) return doFetch(input, init);      // the signed-in account is its own visitor

    const search = SEARCH.test(url);
    if (search && background && rest?.resting) throw new Error("search is resting");      // leave what is let through to the person typing
    const tries = search && rest?.resting ? 1 : 3;
    if (search && ++asked > 25) { visitor = newVisitor(); asked = 1; }

    const send = (n) => {
      let to = url, text = body;
      const h = { ...headers }, who = n > 0 ? newVisitor() : search ? visitor : null;
      if (who) {
        try {
          const o = JSON.parse(body);
          if (o.context?.client) { o.context.client.visitorData = who; text = JSON.stringify(o); }
          h["x-goog-visitor-id"] = who;
        } catch { /* not JSON: the same request again */ }
      }
      if (n === 2) to = url.replace(/^https:\/\/(www|music)\.youtube\.com\//, "https://youtubei.googleapis.com/");      // the address YouTube's own apps use
      return doFetch(to, { method: "POST", headers: h, body: text });
    };
    return slots[search ? 1 : 0](() => new Promise((resolve, reject) => {
      let sent = 0, open = 0, done = false, timer = null, worst = null;
      const again = () => {
        clearTimeout(timer);
        if (done || sent >= tries) return;
        const n = sent++;
        open++;
        if (sent < tries) timer = setTimeout(again, hedge);
        send(n).then((r) => {
          open--;
          if (search && (r.status === 403 || r.status === 429)) { rest?.refused(); visitor = newVisitor(); asked = 0; }
          if (done) return;
          if (r.status !== 403 && r.status !== 429 && r.status < 500) { done = true; clearTimeout(timer); resolve(r); return; }
          worst = { r };
          next();
        }, (e) => { open--; worst ??= { e }; if (!done) next(); });
      };
      const next = () => {
        if (sent < tries) { again(); return; }
        if (open) return;
        done = true;
        if (worst.r) resolve(worst.r); else reject(worst.e);
      };
      again();
    }));
  };
}
