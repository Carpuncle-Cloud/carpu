// lana-ki-mcp-proxy 2.1.0 (Auftrag A-20261125-CLOUDFLARE, LANA-012.06/.10)
// Basis: live gelesener Stand 2.0.0 vom 25.11.2026. Unveraendert: MCP-Relay ueber KV QUEUE zum Laptop-Agenten,
// Token-Pruefung ueber Service AUTH (lana-ki-auth). Neu:
//  - Agent-Token und Webhook-Secret werden in konstanter Zeit verglichen.
//  - MCP: Benachrichtigungen (ohne id) -> 202 ohne Inhalt, ping, nur POST (sonst 405).
//  - POST /webhooks/cloudflare: Cloudflare Notifications (Header cf-webhook-auth), max. 64 KiB JSON,
//    gespeichert als evt:<sha256> in derselben KV (7 Tage), keine Rohdaten.
//  - GET /agent/events, POST /agent/events/ack: der Laptop-Agent holt Ereignisse ab und bestaetigt sie.
// Benoetigte Bindungen: QUEUE (KV), AGENT_TOKEN (Secret), AUTH (Service). Neu und optional:
// CLOUDFLARE_WEBHOOK_SECRET (Secret); fehlt es, antwortet /webhooks/cloudflare mit 503.

const QUEUE_TTL = 90;
const EVENT_TTL = 604800;
const MAX_WEBHOOK_BYTES = 65536;
const MCP_AUDIENCE = 'https://gateway.lana-ki.de/mcp';
const enc = new TextEncoder();

function json(o, s, headers) {
  return new Response(JSON.stringify(o), { status: s || 200, headers: { 'Content-Type': 'application/json', ...(headers || {}) } });
}

async function gleich(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || !a || !b) return false;
  const [x, y] = await Promise.all([crypto.subtle.digest('SHA-256', enc.encode(a)), crypto.subtle.digest('SHA-256', enc.encode(b))]);
  const u = new Uint8Array(x), v = new Uint8Array(y);
  let d = 0;
  for (let i = 0; i < u.length; i++) d |= u[i] ^ v[i];
  return d === 0;
}

async function agentOk(request, env) {
  return gleich(request.headers.get('X-Agent-Token') || '', env.AGENT_TOKEN || '');
}

async function inhaltBegrenzt(request, max) {
  if (!request.body) return new Uint8Array(0);
  const reader = request.body.getReader();
  const teile = [];
  let gesamt = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    gesamt += value.byteLength;
    if (gesamt > max) { await reader.cancel(); return null; }
    teile.push(value);
  }
  const bytes = new Uint8Array(gesamt);
  let pos = 0;
  for (const t of teile) { bytes.set(t, pos); pos += t.byteLength; }
  return bytes;
}

function hex(buf) {
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
}

function kuerzen(v, n) {
  return typeof v === 'string' ? v.slice(0, n) : null;
}

async function cloudflareWebhook(request, env) {
  if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405, { Allow: 'POST' });
  if (!env.CLOUDFLARE_WEBHOOK_SECRET) return json({ error: 'webhook_not_configured' }, 503);
  if (!(await gleich(request.headers.get('cf-webhook-auth') || '', env.CLOUDFLARE_WEBHOOK_SECRET))) {
    return json({ error: 'unauthorized' }, 401);
  }
  if (!(request.headers.get('content-type') || '').toLowerCase().includes('application/json')) {
    return json({ error: 'json_required' }, 415);
  }
  const bytes = await inhaltBegrenzt(request, MAX_WEBHOOK_BYTES);
  if (bytes === null) return json({ error: 'payload_too_large' }, 413);
  let daten;
  try { daten = JSON.parse(new TextDecoder().decode(bytes)); } catch { return json({ error: 'bad_json' }, 400); }
  if (!daten || typeof daten !== 'object' || Array.isArray(daten)) return json({ error: 'bad_event' }, 400);
  const id = hex(await crypto.subtle.digest('SHA-256', bytes));
  const ereignis = {
    quelle: 'cloudflare', typ: kuerzen(daten.alert_type, 100), name: kuerzen(daten.name, 200),
    text: kuerzen(daten.text, 500), ts: typeof daten.ts === 'number' ? daten.ts : null,
    empfangen: new Date().toISOString(), sha256: id,
  };
  await env.QUEUE.put('evt:' + id, JSON.stringify(ereignis), { expirationTtl: EVENT_TTL });
  return json({ accepted: true, id }, 202);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const now = Date.now();

    if (url.pathname === '/webhooks/cloudflare') return cloudflareWebhook(request, env);

    if (url.pathname.startsWith('/agent/')) {
      if (!(await agentOk(request, env))) return new Response('forbidden', { status: 403 });
      if (url.pathname === '/agent/poll' && request.method === 'GET') {
        const list = await env.QUEUE.list({ prefix: 'req:' });
        const pending = [];
        for (const k of list.keys) {
          const v = await env.QUEUE.get(k.name);
          if (v) { const r = JSON.parse(v); if (r.status === 'pending') pending.push({ id: k.name.slice(4), tool: r.tool, args: r.args }); }
        }
        return json(pending);
      }
      if (url.pathname === '/agent/result' && request.method === 'POST') {
        const b = await request.json();
        if (!b || typeof b.id !== 'string') return json({ error: 'bad_request' }, 400);
        await env.QUEUE.put('res:' + b.id, JSON.stringify(b.result), { expirationTtl: QUEUE_TTL });
        await env.QUEUE.delete('req:' + b.id);
        return json({ ok: true });
      }
      if (url.pathname === '/agent/tools' && request.method === 'POST') {
        const b = await request.json();
        await env.QUEUE.put('tools', JSON.stringify(b.tools), { expirationTtl: 86400 });
        return json({ ok: true });
      }
      if (url.pathname === '/agent/events' && request.method === 'GET') {
        const list = await env.QUEUE.list({ prefix: 'evt:', limit: 50 });
        const ereignisse = [];
        for (const k of list.keys) {
          const v = await env.QUEUE.get(k.name);
          if (v) ereignisse.push({ id: k.name.slice(4), ...JSON.parse(v) });
        }
        return json(ereignisse);
      }
      if (url.pathname === '/agent/events/ack' && request.method === 'POST') {
        const b = await request.json();
        const ids = Array.isArray(b && b.ids) ? b.ids.filter(i => typeof i === 'string' && /^[0-9a-f]{64}$/.test(i)) : [];
        for (const i of ids) await env.QUEUE.delete('evt:' + i);
        return json({ ok: true, geloescht: ids.length });
      }
      return new Response('not found', { status: 404 });
    }

    if (url.pathname === '/mcp') {
      const auth = request.headers.get('Authorization');
      if (!auth || !auth.startsWith('Bearer ')) return json({ error: 'missing_token' }, 401);
      const token = auth.substring(7);
      let val;
      try { val = await env.AUTH.validateToken(MCP_AUDIENCE, token); } catch (e) { val = { valid: false, error: e.message }; }
      if (!val.valid) return json({ error: 'invalid_token', detail: val.error }, 401);
      if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405, { Allow: 'POST' });

      let body;
      try { body = await request.json(); } catch { return json({ error: 'bad_json' }, 400); }
      if (!body || typeof body.method !== 'string') return json({ jsonrpc: '2.0', id: null, error: { code: -32600, message: 'invalid request' } }, 400);
      if (body.id === undefined || body.method.startsWith('notifications/')) return new Response(null, { status: 202 });

      if (body.method === 'initialize') return json({ jsonrpc: '2.0', id: body.id, result: { protocolVersion: '2026-07-28', capabilities: { tools: { listChanged: false } }, serverInfo: { name: 'lana-ki-mcp', version: '2.1.0' } } });
      if (body.method === 'ping') return json({ jsonrpc: '2.0', id: body.id, result: {} });
      if (body.method === 'tools/list') {
        const t = await env.QUEUE.get('tools');
        return json({ jsonrpc: '2.0', id: body.id, result: { tools: t ? JSON.parse(t) : [] } });
      }
      if (body.method === 'tools/call') {
        const reqId = crypto.randomUUID();
        await env.QUEUE.put('req:' + reqId, JSON.stringify({ status: 'pending', tool: body.params?.name, args: body.params?.arguments || {}, ts: now }), { expirationTtl: QUEUE_TTL });
        for (let i = 0; i < 40; i++) {
          await new Promise(r => setTimeout(r, 500));
          const res = await env.QUEUE.get('res:' + reqId);
          if (res) { await env.QUEUE.delete('res:' + reqId); return json({ jsonrpc: '2.0', id: body.id, result: JSON.parse(res) }); }
        }
        return json({ jsonrpc: '2.0', id: body.id, result: { content: [{ type: 'text', text: 'timeout: laptop agent did not respond in 20s' }], isError: true } });
      }
      return json({ jsonrpc: '2.0', id: body.id, error: { code: -32601, message: 'method not found' } });
    }
    return new Response('not found', { status: 404 });
  }
};
