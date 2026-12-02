// lana-browserbase-webhook 1.0.0 (Auftrag A-20261202-BROWSERBASE): Empfaenger fuer Browserbase-Webhooks.
// - Prueft jede Zustellung nach Standard Webhooks: HMAC-SHA256 ueber "webhook-id.webhook-timestamp.<roher Body>",
//   Zeitfenster 5 Minuten, Vergleich ueber crypto.subtle.verify (konstante Zeit).
// - Das Signatur-Secret kommt nur aus dem Worker-Secret BROWSERBASE_WEBHOOK_SECRET; fehlt es, antwortet POST mit 503.
// - Speichert pro Ereignis nur eine Kurzfassung (Typ, IDs, Status) in KV EVENTS fuer 7 Tage, keine Parameter und
//   keine Ergebnisse. Doppelte Zustellungen (gleiche Ereignis-ID) werden nur bestaetigt.
// - Antwortet sofort mit 204, Browserbase gibt jeder Zustellung 15 Sekunden.
const VERSION = '1.0.0';
const WORKER = 'lana-browserbase-webhook';
const PFADE = new Set(['/', '/webhooks/browserbase']);
const MAX_BODY = 65536;
const MAX_SKEW_S = 300;
const MAX_SIGS = 10;
const TTL_S = 7 * 24 * 3600;
const enc = new TextEncoder();

function json(o, s = 200) {
  return new Response(JSON.stringify(o), { status: s, headers: { 'Content-Type': 'application/json' } });
}

function b64ToBytes(s) {
  if (typeof s !== 'string' || s.length === 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null;
  try {
    const bin = atob(s);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

export async function verifyStandardWebhook(secret, id, timestamp, signatureHeader, body,
  nowS = Math.floor(Date.now() / 1000)) {
  if (typeof secret !== 'string' || secret.length === 0) return false;
  if (typeof id !== 'string' || id.length === 0 || id.length > 256) return false;
  if (!/^\d{1,12}$/.test(timestamp || '') || Math.abs(nowS - Number(timestamp)) > MAX_SKEW_S) return false;
  const keyBytes = b64ToBytes(secret.startsWith('whsec_') ? secret.slice(6) : secret);
  if (!keyBytes) return false;
  const sigs = String(signatureHeader || '').split(' ').filter(Boolean)
    .map(teil => teil.split(','))
    .filter(t => t.length === 2 && t[0] === 'v1')
    .map(t => b64ToBytes(t[1]))
    .filter(b => b && b.length === 32);
  if (sigs.length === 0 || sigs.length > MAX_SIGS) return false;
  const bodyBytes = typeof body === 'string' ? enc.encode(body) : body;
  const kopf = enc.encode(`${id}.${timestamp}.`);
  const daten = new Uint8Array(kopf.length + bodyBytes.length);
  daten.set(kopf, 0);
  daten.set(bodyBytes, kopf.length);
  try {
    const key = await crypto.subtle.importKey('raw', keyBytes, { name: 'HMAC', hash: 'SHA-256' }, false, ['verify']);
    for (const sig of sigs) {
      if (await crypto.subtle.verify('HMAC', key, sig, daten)) return true;
    }
  } catch {
    return false;
  }
  return false;
}

function kurz(v, n = 120) {
  if (typeof v === 'string') return v.slice(0, n);
  if (typeof v === 'number' || typeof v === 'boolean') return v;
  return undefined;
}

function liste(v, n = 10) {
  return Array.isArray(v) ? v.filter(x => typeof x === 'string').slice(0, n).map(x => x.slice(0, 120)) : undefined;
}

// Dokumentiert ist der Umschlag {id, type, resourceId, data}; die Zustellhistorie vom 02.12.2026 zeigt fuer
// functions.builds.failed aber flache Nutzdaten (functionBuildId, functionIds, transitionedAt). Felder werden
// deshalb zuerst in data, dann auf oberster Ebene gesucht.
export function zusammenfassung(ereignis, webhookId, timestamp) {
  const d = ereignis && typeof ereignis.data === 'object' && ereignis.data !== null ? ereignis.data : {};
  const feld = name => kurz(d[name] ?? ereignis[name]);
  return {
    eventId: kurz(ereignis.id),
    type: kurz(ereignis.type),
    resourceId: kurz(ereignis.resourceId),
    webhookId: kurz(webhookId),
    timestamp: Number(timestamp),
    received: new Date().toISOString(),
    status: feld('status'),
    functionId: feld('functionId'),
    functionIds: liste(d.functionIds ?? ereignis.functionIds),
    functionBuildId: feld('functionBuildId'),
    invocationId: feld('invocationId'),
    sessionId: feld('sessionId'),
    transitionedAt: feld('transitionedAt'),
  };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!PFADE.has(url.pathname)) return json({ error: 'not_found' }, 404);
    if (request.method === 'GET' || request.method === 'HEAD') {
      return json({
        status: 'ok', worker: WORKER, version: VERSION,
        configured: Boolean(env.BROWSERBASE_WEBHOOK_SECRET), storage: Boolean(env.EVENTS),
      });
    }
    if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
    if (!env.BROWSERBASE_WEBHOOK_SECRET) return json({ error: 'webhook_not_configured' }, 503);
    if (Number(request.headers.get('content-length') || 0) > MAX_BODY) return json({ error: 'too_large' }, 413);

    const body = new Uint8Array(await request.arrayBuffer());
    if (body.byteLength > MAX_BODY) return json({ error: 'too_large' }, 413);
    const id = request.headers.get('webhook-id');
    const ts = request.headers.get('webhook-timestamp');
    const ok = await verifyStandardWebhook(env.BROWSERBASE_WEBHOOK_SECRET, id, ts,
      request.headers.get('webhook-signature'), body);
    if (!ok) return json({ error: 'invalid_signature' }, 401);

    let ereignis;
    try { ereignis = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(body)); } catch { return json({ error: 'bad_json' }, 400); }
    if (!ereignis || typeof ereignis !== 'object' || Array.isArray(ereignis)) return json({ error: 'bad_json' }, 400);

    const kurzfassung = zusammenfassung(ereignis, id, ts);
    const schluessel = 'bb:' + (kurzfassung.eventId || kurzfassung.webhookId);
    if (env.EVENTS) {
      if (await env.EVENTS.get(schluessel)) return new Response(null, { status: 204, headers: { 'X-Lana-Duplicate': '1' } });
      await env.EVENTS.put(schluessel, JSON.stringify(kurzfassung), { expirationTtl: TTL_S });
    }
    console.log(JSON.stringify({ worker: WORKER, ...kurzfassung }));
    return new Response(null, { status: 204 });
  },
};
