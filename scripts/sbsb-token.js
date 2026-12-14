/*
 * 烧饼论坛 Token 抓取 (Surge http-request 脚本)
 * 抓取 sb.sb 请求里的 access_token 和 OAuth 请求里的 client_id，
 * 保存到 Surge 持久化存储，并在抓到新值时弹通知。
 */

const req = $request;
let hitToken = false;
let hitClient = false;

// 1) access_token：Authorization: Bearer <token>
const headers = req.headers || {};
const authKey = Object.keys(headers).find(k => k.toLowerCase() === "authorization");
if (authKey) {
  const m = /Bearer\s+([A-Za-z0-9\-._~+/]+=*)/i.exec(headers[authKey]);
  if (m && m[1]) {
    const token = m[1];
    const old = $persistentStore.read("sbsb_access_token");
    if (token !== old) {
      $persistentStore.write(token, "sbsb_access_token");
      $persistentStore.write(String(Date.now()), "sbsb_access_token_at");
      hitToken = true;
    }
  }
}

// 2) client_id：OAuth/token 请求体（表单或 JSON）或 URL 参数
function findClientId(str) {
  if (!str) return null;
  let m = /[?&]client_id=([^&\s"']+)/.exec(str);
  if (m) return decodeURIComponent(m[1]);
  m = /"client_id"\s*:\s*"([^"]+)"/.exec(str);
  if (m) return m[1];
  m = /(?:^|&)client_id=([^&\s"']+)/.exec(str);
  if (m) return decodeURIComponent(m[1]);
  return null;
}
let clientId = findClientId(req.url) || findClientId(req.body);
if (clientId) {
  const old = $persistentStore.read("sbsb_client_id");
  if (clientId !== old) {
    $persistentStore.write(clientId, "sbsb_client_id");
    hitClient = true;
  }
}

if (hitToken || hitClient) {
  let body = "";
  if (hitToken) body += "access_token 已更新\n";
  if (hitClient) body += "client_id: " + $persistentStore.read("sbsb_client_id") + "\n";
  body += "打开 Surge 持久化存储查看完整值";
  $notification.post("烧饼论坛 Token 抓取", "", body);
}

$done({});
