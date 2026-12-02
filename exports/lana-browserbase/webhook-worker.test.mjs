// Tests fuer lana-browserbase-webhook 1.0.0 (node --test). Eigenes Test-Secret, keine echten Browserbase-Daten.
// Signiert unabhaengig vom Worker mit node:crypto nach Standard Webhooks.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac, randomBytes } from 'node:crypto';
import worker, { verifyStandardWebhook } from './webhook-worker.mjs';

const ROH = randomBytes(24);
const SECRET = 'whsec_' + ROH.toString('base64');
const jetzt = () => String(Math.floor(Date.now() / 1000));
const signatur = (id, ts, body, schluessel = ROH) =>
  'v1,' + createHmac('sha256', schluessel).update(`${id}.${ts}.${body}`).digest('base64');

function anfrage(body, { id = 'msg_' + randomBytes(6).toString('hex'), ts = jetzt(), sig, pfad = '/' } = {}) {
  return new Request('https://test.invalid' + pfad, {
    method: 'POST', body,
    headers: { 'Content-Type': 'application/json', 'webhook-id': id, 'webhook-timestamp': ts,
      'webhook-signature': sig ?? signatur(id, ts, body) },
  });
}

function kvMock() {
  const daten = new Map();
  return { daten, async get(k) { return daten.get(k) ?? null; }, async put(k, v, o) { daten.set(k, { v, o }); } };
}

const ereignis = (id = 'evt-1') => JSON.stringify({
  id, type: 'functions.invocations.completed', resourceId: 'inv-1',
  data: { status: 'COMPLETED', functionId: 'fn-1', sessionId: 'sess-1', results: { geheim: 'nicht speichern' } },
});

test('GET liefert Status und meldet, ob Secret und Speicher gebunden sind', async () => {
  const r = await worker.fetch(new Request('https://x.invalid/'), { BROWSERBASE_WEBHOOK_SECRET: SECRET });
  assert.equal(r.status, 200);
  const d = await r.json();
  assert.equal(d.worker, 'lana-browserbase-webhook');
  assert.equal(d.configured, true);
  assert.equal(d.storage, false);
  assert.equal(JSON.stringify(d).includes(SECRET), false);
});

test('Unbekannter Pfad 404, falsche Methode 405, fehlendes Secret 503', async () => {
  assert.equal((await worker.fetch(new Request('https://x.invalid/anders'), {})).status, 404);
  assert.equal((await worker.fetch(new Request('https://x.invalid/', { method: 'PUT', body: '{}' }), { BROWSERBASE_WEBHOOK_SECRET: SECRET })).status, 405);
  assert.equal((await worker.fetch(anfrage(ereignis()), {})).status, 503);
});

test('Gueltige Zustellung: 204, Kurzfassung ohne Ergebnisse in KV, 7 Tage Ablauf', async () => {
  const EVENTS = kvMock();
  const r = await worker.fetch(anfrage(ereignis('evt-ok')), { BROWSERBASE_WEBHOOK_SECRET: SECRET, EVENTS });
  assert.equal(r.status, 204);
  const eintrag = EVENTS.daten.get('bb:evt-ok');
  assert.ok(eintrag);
  const k = JSON.parse(eintrag.v);
  assert.equal(k.type, 'functions.invocations.completed');
  assert.equal(k.status, 'COMPLETED');
  assert.equal(k.functionId, 'fn-1');
  assert.equal(eintrag.v.includes('nicht speichern'), false);
  assert.equal(eintrag.o.expirationTtl, 604800);
});

test('Flache Nutzdaten wie in der Zustellhistorie (functions.builds.failed) werden erfasst', async () => {
  const EVENTS = kvMock();
  const flach = JSON.stringify({ functionBuildId: 'build-1', functionIds: ['fn-a'], transitionedAt: '2026-12-01T23:04:55.491374883' });
  const id = 'msg_flach';
  const r = await worker.fetch(anfrage(flach, { id }), { BROWSERBASE_WEBHOOK_SECRET: SECRET, EVENTS });
  assert.equal(r.status, 204);
  const k = JSON.parse(EVENTS.daten.get('bb:msg_flach').v);
  assert.equal(k.functionBuildId, 'build-1');
  assert.deepEqual(k.functionIds, ['fn-a']);
  assert.equal(k.transitionedAt, '2026-12-01T23:04:55.491374883');
  assert.equal(k.eventId, undefined);
});

test('Auch unter /webhooks/browserbase und ohne whsec_-Praefix gueltig', async () => {
  const ohne = ROH.toString('base64');
  const r = await worker.fetch(anfrage(ereignis(), { pfad: '/webhooks/browserbase' }), { BROWSERBASE_WEBHOOK_SECRET: ohne });
  assert.equal(r.status, 204);
});

test('Doppelte Zustellung wird erkannt und nur bestaetigt', async () => {
  const EVENTS = kvMock();
  const env = { BROWSERBASE_WEBHOOK_SECRET: SECRET, EVENTS };
  assert.equal((await worker.fetch(anfrage(ereignis('evt-dup')), env)).status, 204);
  const zweite = await worker.fetch(anfrage(ereignis('evt-dup')), env);
  assert.equal(zweite.status, 204);
  assert.equal(zweite.headers.get('X-Lana-Duplicate'), '1');
  assert.equal(EVENTS.daten.size, 1);
});

test('Abgewiesen: ohne Signatur, fremdes Secret, veraltet, aus der Zukunft, ohne webhook-id', async () => {
  const env = { BROWSERBASE_WEBHOOK_SECRET: SECRET };
  const b = ereignis();
  assert.equal((await worker.fetch(anfrage(b, { sig: '' }), env)).status, 401);
  assert.equal((await worker.fetch(anfrage(b, { sig: signatur('x', jetzt(), b, randomBytes(24)) }), env)).status, 401);
  const alt = String(Number(jetzt()) - 600);
  assert.equal((await worker.fetch(anfrage(b, { ts: alt, sig: signatur('m1', alt, b) , id: 'm1' }), env)).status, 401);
  const zukunft = String(Number(jetzt()) + 600);
  assert.equal((await worker.fetch(anfrage(b, { ts: zukunft, sig: signatur('m2', zukunft, b), id: 'm2' }), env)).status, 401);
  const ts = jetzt();
  const ohneId = new Request('https://x.invalid/', { method: 'POST', body: b,
    headers: { 'webhook-timestamp': ts, 'webhook-signature': signatur('', ts, b) } });
  assert.equal((await worker.fetch(ohneId, env)).status, 401);
});

test('Nach dem Signieren veraenderter Inhalt wird abgewiesen', async () => {
  const id = 'msg_manip'; const ts = jetzt(); const b = ereignis();
  const r = anfrage(b.replace('COMPLETED', 'FAILED'), { id, ts, sig: signatur(id, ts, b) });
  assert.equal((await worker.fetch(r, { BROWSERBASE_WEBHOOK_SECRET: SECRET })).status, 401);
});

test('Mehrere Signaturen im Header: eine gueltige reicht, nur v1 zaehlt', async () => {
  const id = 'msg_multi'; const ts = jetzt(); const b = ereignis();
  const falsch = signatur(id, ts, b, randomBytes(24));
  const richtig = signatur(id, ts, b);
  const env = { BROWSERBASE_WEBHOOK_SECRET: SECRET };
  assert.equal((await worker.fetch(anfrage(b, { id, ts, sig: `${falsch} ${richtig}` }), env)).status, 204);
  assert.equal((await worker.fetch(anfrage(b, { id, ts, sig: richtig.replace('v1,', 'v2,') }), env)).status, 401);
});

test('Zu grosser Inhalt 413, kein JSON nach gueltiger Signatur 400', async () => {
  const env = { BROWSERBASE_WEBHOOK_SECRET: SECRET };
  assert.equal((await worker.fetch(anfrage('x'.repeat(70000)), env)).status, 413);
  assert.equal((await worker.fetch(anfrage('kein json'), env)).status, 400);
  assert.equal((await worker.fetch(anfrage('[1,2]'), env)).status, 400);
});

test('verifyStandardWebhook lehnt kaputte Secrets und Signaturen ab', async () => {
  const ts = jetzt();
  assert.equal(await verifyStandardWebhook('', 'a', ts, signatur('a', ts, '{}'), '{}'), false);
  assert.equal(await verifyStandardWebhook('whsec_%%%', 'a', ts, signatur('a', ts, '{}'), '{}'), false);
  assert.equal(await verifyStandardWebhook(SECRET, 'a', ts, 'v1,kurz', '{}'), false);
  assert.equal(await verifyStandardWebhook(SECRET, 'a', 'abc', signatur('a', 'abc', '{}'), '{}'), false);
  assert.equal(await verifyStandardWebhook(SECRET, 'a', ts, signatur('a', ts, '{}'), '{}'), true);
});
