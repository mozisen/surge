#!/usr/bin/env bash
# po0fw：先查询再加白、HTTP 429 冷却。需要 node。
set -e
repo=$(cd "$(dirname "$0")/.." && pwd)
command -v node >/dev/null || { echo "SKIP: 需要 node"; exit 0; }
SCRIPT="$repo/scripts/Po0fw.js" node - <<'JS'
const fs = require("fs"), vm = require("vm");
const src = fs.readFileSync(process.env.SCRIPT, "utf8");
const IP = "1.2.3.4";
function listed(ip) { return JSON.stringify({ enabled: true, whitelist: ip ? [{ ip, slot: null }] : [], limit: 5, currentIp: IP }); }
function run({ get, post, store = {}, args = "", trigger = "cron", head }) {
  return new Promise((resolve, reject) => {
    const calls = { get: 0, post: 0, head: 0, notify: 0 };
    const sandbox = {
      $environment: { "surge-version": "6.0" },
      $argument: "tokens=pgnfw_test&log_level=off&trigger=" + trigger + args,
      $persistentStore: { read: k => store[k] === undefined ? null : store[k], write: (v, k) => { store[k] = v; return true; } },
      $notification: { post: () => calls.notify++ },
      $httpClient: {
        get: (o, cb) => { calls.get++; const r = get(o); r.err ? cb(r.err) : cb(null, { status: r.status, headers: r.headers || {} }, r.body); },
        post: (o, cb) => { calls.post++; if (!/\/add/.test(o.url)) throw new Error("POST 路径错误"); const r = post(o); cb(null, { status: r.status, headers: r.headers || {} }, r.body); },
        head: (o, cb) => { calls.head++; const r = head ? head() : { status: 204 }; cb(null, { status: r.status }, ""); },
      },
      console: { log: () => {} },
      setTimeout: (f) => setImmediate(f),
      $done: (out) => resolve({ calls, store, out }),
    };
    sandbox.$script = { startTime: new Date() };
    vm.createContext(sandbox);
    try { vm.runInContext(src, sandbox); } catch (e) { reject(e); }
    setTimeout(() => reject(new Error("超时未调用 $done")), 5000);
  });
}
function ok(c, m) { if (!c) { console.error("FAIL: " + m); process.exit(1); } console.log("ok - " + m); }
const tooMany = { status: 429, headers: { "Retry-After": "120" }, body: JSON.stringify({ error: "Too many firewall update attempts. Please try again later." }) };
(async () => {
  let r = await run({ get: () => ({ status: 200, body: listed(IP) }), post: () => tooMany, trigger: "network-changed" });
  ok(r.calls.get === 1 && r.calls.post === 0, "已在白名单时只查询，不 POST 加白");
  ok(r.calls.notify === 1, "首次成功（状态变化）通知一次");

  r = await run({ get: () => ({ status: 200, body: listed(null) }), post: () => ({ status: 200, body: listed(IP) }) });
  ok(r.calls.get === 1 && r.calls.post === 1, "不在白名单时 POST 一次");

  const store = {};
  r = await run({ store, get: () => ({ status: 200, body: listed(null) }), post: () => tooMany });
  const key = Object.keys(store).find(k => k.indexOf("po0_fw_cooldown_") === 0);
  ok(r.calls.post === 1 && key && Number(store[key]) - Date.now() > 100000 && Number(store[key]) - Date.now() <= 120000, "429 按 Retry-After 写入冷却");
  ok(r.calls.notify === 1, "429 首次通知");
  r = await run({ store, get: () => ({ status: 200, body: listed(null) }), post: () => tooMany, trigger: "network-changed" });
  ok(r.calls.post === 0, "冷却期内不再 POST");
  ok(r.calls.notify === 0, "冷却期内不重复通知");
  r = await run({ store, get: () => ({ status: 200, body: listed(IP) }), post: () => tooMany });
  ok(r.calls.post === 0, "冷却期内若已在白名单，直接判定成功");

  const s2 = {};
  await run({ store: s2, get: () => ({ status: 200, body: listed(null) }), post: () => ({ status: 429, body: "{}" }) });
  const k2 = Object.keys(s2).find(k => k.indexOf("po0_fw_cooldown_") === 0);
  ok(Math.abs(Number(s2[k2]) - Date.now() - 600000) < 5000, "无 Retry-After 时默认冷却 10 分钟");

  r = await run({ get: () => ({ err: "timeout" }), post: () => ({ status: 200, body: listed(IP) }) });
  ok(r.calls.post === 1, "查询失败时回退为直接加白");

  r = await run({ get: () => ({ status: 200, body: listed(IP) }), post: () => tooMany, args: "&test_proxy=Node&retry_count=2", head: () => ({ status: 503 }) });
  ok(r.calls.post === 0 && r.calls.head === 3, "代理检测失败重试时，已在白名单不再重复加白");
})().catch(e => { console.error("FAIL: " + (e && e.stack || e)); process.exit(1); });
JS
