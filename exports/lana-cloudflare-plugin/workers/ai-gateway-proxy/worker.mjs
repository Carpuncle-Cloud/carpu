// ai-gateway-proxy 2.0.0 (Auftrag A-20261125-CLOUDFLARE, LANA-012.06/.08)
// Basis: live gelesener Stand vom 25.11.2026. Unveraendert: /health, /mcp und /agent/* gehen an den Service MCP.
// Neu:
//  - /webhooks/* geht ebenfalls an den Service MCP (lana-ki-mcp-proxy).
//  - Der KI-Proxy zu gateway.ai.cloudflare.com ist nicht mehr offen: nur Pfade unter AI_GATEWAY_PATH_PREFIX
//    (eigenes Gateway) und nur mit gueltigem Lana-Token im Header X-Lana-Token, geprueft ueber Service AUTH.
//    Der Header wird vor der Weiterleitung entfernt; Authorization bleibt fuer den Anbieterschluessel frei.
//  - CORS nur fuer die eigenen Ursprungsadressen statt '*'.
// Fehlen AI_GATEWAY_PATH_PREFIX (Text-Variable) oder AUTH (Service lana-ki-auth), ist der KI-Proxy gesperrt (503).

const ERLAUBTE_URSPRUENGE = ['https://lana-ki.de', 'https://lana-ki.app', 'https://lana-ki-chat.lanaki.workers.dev'];
const AI_AUDIENCE = 'https://gateway.lana-ki.de/mcp';

function json(o, s, headers) {
  return new Response(JSON.stringify(o), { status: s || 200, headers: { 'Content-Type': 'application/json', ...(headers || {}) } });
}

function cors(request) {
  const origin = request.headers.get('Origin');
  if (!origin || !ERLAUBTE_URSPRUENGE.includes(origin)) return {};
  return { 'Access-Control-Allow-Origin': origin, Vary: 'Origin' };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/' || url.pathname === '/health') {
      return json({ status: 'ok', gateway: 'lana-ai-gateway', proxy: 'gateway.lana-ki.de', mcp_endpoint: '/mcp',
        agent_endpoints: ['/agent/poll', '/agent/result', '/agent/tools', '/agent/events'], webhooks: ['/webhooks/cloudflare'] });
    }
    if (url.pathname === '/mcp' || url.pathname.startsWith('/mcp/') || url.pathname.startsWith('/agent/') || url.pathname.startsWith('/webhooks/')) {
      if (!env.MCP) return json({ error: 'mcp_binding_missing' }, 503);
      return env.MCP.fetch(request);
    }

    const prefix = env.AI_GATEWAY_PATH_PREFIX;
    if (!prefix || !env.AUTH) return json({ error: 'ai_proxy_not_configured' }, 503);
    if (request.method === 'OPTIONS') {
      const h = cors(request);
      if (!h['Access-Control-Allow-Origin']) return new Response(null, { status: 403 });
      return new Response(null, { status: 204, headers: { ...h, 'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Lana-Token', 'Access-Control-Max-Age': '600' } });
    }
    if (!url.pathname.startsWith(prefix)) return json({ error: 'not_found' }, 404, cors(request));
    const token = request.headers.get('X-Lana-Token');
    if (!token) return json({ error: 'missing_token' }, 401, cors(request));
    let val;
    try { val = await env.AUTH.validateToken(env.AI_PROXY_AUDIENCE || AI_AUDIENCE, token); } catch (e) { val = { valid: false }; }
    if (!val.valid) return json({ error: 'invalid_token' }, 401, cors(request));

    const h = new Headers(request.headers);
    h.delete('X-Lana-Token');
    h.set('Host', 'gateway.ai.cloudflare.com');
    const mitInhalt = request.method !== 'GET' && request.method !== 'HEAD';
    const pr = new Request('https://gateway.ai.cloudflare.com' + url.pathname + url.search, {
      method: request.method, headers: h,
      ...(mitInhalt ? { body: request.body, duplex: 'half' } : {}),
    });
    const resp = await fetch(pr);
    const rh = new Headers(resp.headers);
    rh.delete('Access-Control-Allow-Origin');
    rh.delete('Access-Control-Allow-Credentials');
    for (const [k, v] of Object.entries(cors(request))) rh.set(k, v);
    return new Response(resp.body, { status: resp.status, statusText: resp.statusText, headers: rh });
  }
};
