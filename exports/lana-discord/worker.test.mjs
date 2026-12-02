// Tests fuer lana-discord 1.0.0 (node --test). Eigenes Ed25519-Schluesselpaar, keine echten Discord-Daten.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import worker, { verifyDiscord } from './worker.mjs';

const enc = new TextEncoder();
const hex = b => Buffer.from(new Uint8Array(b)).toString('hex');
const paar = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
const PUB = hex(await crypto.subtle.exportKey('raw', paar.publicKey));
const jetzt = () => String(Math.floor(Date.now() / 1000));

async function signiert(body, ts = jetzt(), key = paar.privateKey) {
  const sig = hex(await crypto.subtle.sign({ name: 'Ed25519' }, key, enc.encode(ts + body)));
  return new Request('https://test.invalid/', {
    method: 'POST', body, headers: { 'Content-Type': 'application/json', 'X-Signature-Ed25519': sig, 'X-Signature-Timestamp': ts },
  });
}
const GATEWAY = { async fetch() { return new Response('{"status":"ok","gateway":"lana-ai-gateway"}'); } };
const env = { DISCORD_PUBLIC_KEY: PUB, GATEWAY };

test('GET liefert Status ohne Signatur', async () => {
  const r = await worker.fetch(new Request('https://x.invalid/'), env);
  assert.equal(r.status, 200);
  assert.equal((await r.json()).worker, 'lana-discord');
});

test('POST ohne, mit falscher und mit veralteter Signatur wird abgewiesen', async () => {
  assert.equal((await worker.fetch(new Request('https://x.invalid/', { method: 'POST', body: '{"type":1}' }), env)).status, 401);
  const fremd = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
  assert.equal((await worker.fetch(await signiert('{"type":1}', jetzt(), fremd.privateKey), env)).status, 401);
  assert.equal((await worker.fetch(await signiert('{"type":1}', String(Number(jetzt()) - 600)), env)).status, 401);
  assert.equal((await worker.fetch(await signiert('{"type":1}'), { GATEWAY })).status, 401);
});

test('Manipulierter Inhalt nach dem Signieren wird abgewiesen', async () => {
  const r = await signiert('{"type":1}');
  const kopie = new Request(r.url, { method: 'POST', headers: r.headers, body: '{"type":2}' });
  assert.equal((await worker.fetch(kopie, env)).status, 401);
});

test('PING liefert PONG', async () => {
  const r = await worker.fetch(await signiert('{"type":1}'), env);
  assert.deepEqual(await r.json(), { type: 1 });
});

test('/lana-status antwortet nur fuer den Aufrufer mit Gateway-Zustand', async () => {
  const r = await worker.fetch(await signiert(JSON.stringify({ type: 2, data: { name: 'lana-status' } })), env);
  const d = await r.json();
  assert.equal(d.type, 4);
  assert.equal(d.data.flags, 64);
  assert.match(d.data.content, /Gateway: ok \(lana-ai-gateway\)/);
});

test('Gateway-Ausfall ergibt ehrliche Meldung, unbekannter Befehl wird benannt', async () => {
  const kaputt = { DISCORD_PUBLIC_KEY: PUB, GATEWAY: { async fetch() { throw new Error('weg'); } } };
  const d = await (await worker.fetch(await signiert(JSON.stringify({ type: 2, data: { name: 'lana-status' } })), kaputt)).json();
  assert.match(d.data.content, /Gateway: nicht erreichbar/);
  const u = await (await worker.fetch(await signiert(JSON.stringify({ type: 2, data: { name: 'anders' } })), env)).json();
  assert.equal(u.data.content, 'Unbekannter Befehl.');
});

test('verifyDiscord lehnt kaputte Schluessel und Zeitstempel ab', async () => {
  assert.equal(await verifyDiscord('zz', 'aa', jetzt(), ''), false);
  assert.equal(await verifyDiscord(PUB, 'ab'.repeat(64), 'kein-datum', ''), false);
});
