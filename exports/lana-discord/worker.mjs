// lana-discord 1.0.0 (Auftrag A-20261201-DISCORD): Discord-Interaktionen fuer Lana KI.
// - Prueft jede POST-Anfrage mit Ed25519 gegen DISCORD_PUBLIC_KEY (Pflicht laut Discord), Zeitfenster 5 Minuten.
// - Antwortet auf PING und auf den Slash-Befehl /lana-status (Antwort nur fuer den Aufrufer sichtbar).
// - Speichert keine Secrets: Der Bot-Token bleibt in env\discord.env und wird nur vom Setup-Skript auf dem PC benutzt.
// - Gateway-Status ueber die Service-Bindung GATEWAY (ai-gateway-proxy), sonst ueber die oeffentliche Adresse.
const VERSION = '1.0.0';
const GATEWAY_HEALTH = 'https://gateway.lana-ki.de/health';
const MAX_BODY = 65536;
const MAX_SKEW_S = 300;
const enc = new TextEncoder();

function json(o, s = 200) {
  return new Response(JSON.stringify(o), { status: s, headers: { 'Content-Type': 'application/json' } });
}

function hexToBytes(hex) {
  if (typeof hex !== 'string' || hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-fA-F]+$/.test(hex)) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return out;
}

export async function verifyDiscord(publicKeyHex, signatureHex, timestamp, body, nowS = Math.floor(Date.now() / 1000)) {
  const key = hexToBytes(publicKeyHex);
  const sig = hexToBytes(signatureHex);
  if (!key || key.length !== 32 || !sig || sig.length !== 64) return false;
  if (!/^\d{1,12}$/.test(timestamp || '') || Math.abs(nowS - Number(timestamp)) > MAX_SKEW_S) return false;
  try {
    const k = await crypto.subtle.importKey('raw', key, { name: 'Ed25519' }, false, ['verify']);
    return await crypto.subtle.verify({ name: 'Ed25519' }, k, sig, enc.encode(timestamp + body));
  } catch {
    return false;
  }
}

async function gatewayZeile(env) {
  try {
    const req = new Request(GATEWAY_HEALTH, { headers: { 'User-Agent': 'lana-discord/' + VERSION } });
    const r = env.GATEWAY ? await env.GATEWAY.fetch(req) : await fetch(req, { signal: AbortSignal.timeout(2500) });
    const d = await r.json().catch(() => ({}));
    return r.ok && d.status === 'ok' ? `Gateway: ok (${d.gateway || 'ohne Namen'})` : `Gateway: HTTP ${r.status}`;
  } catch {
    return 'Gateway: nicht erreichbar';
  }
}

export default {
  async fetch(request, env) {
    if (request.method === 'GET' || request.method === 'HEAD') {
      return json({ status: 'ok', worker: 'lana-discord', version: VERSION });
    }
    if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

    const body = await request.text();
    if (body.length > MAX_BODY) return json({ error: 'too_large' }, 413);
    const ok = await verifyDiscord(env.DISCORD_PUBLIC_KEY, request.headers.get('X-Signature-Ed25519'),
      request.headers.get('X-Signature-Timestamp'), body);
    if (!ok) return new Response('invalid request signature', { status: 401 });

    let i;
    try { i = JSON.parse(body); } catch { return json({ error: 'bad_json' }, 400); }

    if (i.type === 1) return json({ type: 1 });
    if (i.type === 2 && i.data && i.data.name === 'lana-status') {
      const zeilen = [`Lana KI · lana-discord ${VERSION}`, await gatewayZeile(env), `Zeit (UTC): ${new Date().toISOString()}`];
      return json({ type: 4, data: { content: zeilen.join('\n'), flags: 64 } });
    }
    if (i.type === 2) return json({ type: 4, data: { content: 'Unbekannter Befehl.', flags: 64 } });
    return json({ error: 'unsupported_interaction' }, 400);
  },
};
