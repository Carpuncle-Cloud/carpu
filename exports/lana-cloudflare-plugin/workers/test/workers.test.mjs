// Tests fuer lana-ki-mcp-proxy 2.1.0 und ai-gateway-proxy 2.0.0 mit Ersatz-Bindungen (node --test).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import mcp from '../lana-ki-mcp-proxy/worker.mjs';
import gateway from '../ai-gateway-proxy/worker.mjs';

function kv() {
  const m = new Map();
  return {
    m,
    async get(k) { return m.has(k) ? m.get(k) : null; },
    async put(k, v) { m.set(k, v); },
    async delete(k) { m.delete(k); },
    async list({ prefix = '', limit = 1000 } = {}) {
      return { keys: [...m.keys()].filter(k => k.startsWith(prefix)).slice(0, limit).map(name => ({ name })) };
    },
  };
}
const AUTH = { async validateToken(aud, tok) { return { valid: aud === 'https://gateway.lana-ki.de/mcp' && tok === 'gut', error: 'nein' }; } };
const env = (extra = {}) => ({ QUEUE: kv(), AGENT_TOKEN: 'agent-geheim', AUTH, CLOUDFLARE_WEBHOOK_SECRET: 'wh-geheim', ...extra });
const U = 'https://gateway.lana-ki.de';
const rpc = (body, token = 'gut', method = 'POST') => new Request(U + '/mcp', {
  method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
  body: method === 'POST' ? JSON.stringify(body) : undefined,
});

test('MCP: Token fehlt / ungueltig', async () => {
  const e = env();
  assert.equal((await mcp.fetch(rpc({ jsonrpc: '2.0', id: 1, method: 'initialize' }, null), e)).status, 401);
  const r = await mcp.fetch(rpc({ jsonrpc: '2.0', id: 1, method: 'initialize' }, 'falsch'), e);
  assert.equal(r.status, 401);
  assert.equal((await r.json()).error, 'invalid_token');
});

test('MCP: initialize, Benachrichtigung, ping, GET', async () => {
  const e = env();
  const r = await mcp.fetch(rpc({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }), e);
  assert.equal((await r.json()).result.serverInfo.version, '2.1.0');
  const n = await mcp.fetch(rpc({ jsonrpc: '2.0', method: 'notifications/initialized' }), e);
  assert.equal(n.status, 202);
  assert.equal(await n.text(), '');
  assert.deepEqual((await (await mcp.fetch(rpc({ jsonrpc: '2.0', id: 2, method: 'ping' }), e)).json()).result, {});
  assert.equal((await mcp.fetch(rpc(null, 'gut', 'GET'), e)).status, 405);
});

test('MCP: tools/list und tools/call ueber Laptop-Agent', async () => {
  const e = env();
  const agent = (path, method = 'GET', body, token = 'agent-geheim') => mcp.fetch(new Request(U + path, {
    method, headers: { 'X-Agent-Token': token, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined }), e);
  assert.equal((await agent('/agent/poll', 'GET', null, 'falsch')).status, 403);
  await agent('/agent/tools', 'POST', { tools: [{ name: 'lana_status', inputSchema: { type: 'object' } }] });
  const liste = await (await mcp.fetch(rpc({ jsonrpc: '2.0', id: 3, method: 'tools/list' }), e)).json();
  assert.equal(liste.result.tools[0].name, 'lana_status');
  const aufruf = mcp.fetch(rpc({ jsonrpc: '2.0', id: 4, method: 'tools/call', params: { name: 'lana_status', arguments: {} } }), e);
  let offen = [];
  for (let i = 0; i < 20 && !offen.length; i++) { await new Promise(r => setTimeout(r, 100)); offen = await (await agent('/agent/poll')).json(); }
  assert.equal(offen[0].tool, 'lana_status');
  await agent('/agent/result', 'POST', { id: offen[0].id, result: { content: [{ type: 'text', text: 'ok' }] } });
  const antwort = await (await aufruf).json();
  assert.equal(antwort.result.content[0].text, 'ok');
});

test('Webhook: Konfiguration, Secret, Typ, Groesse, Speicherung, Abholung', async () => {
  const hook = (e, body, headers = {}) => mcp.fetch(new Request(U + '/webhooks/cloudflare', {
    method: 'POST', headers: { 'Content-Type': 'application/json', 'cf-webhook-auth': 'wh-geheim', ...headers }, body }), e);
  const ohne = env({ CLOUDFLARE_WEBHOOK_SECRET: undefined });
  assert.equal((await hook(ohne, '{}')).status, 503);
  const e = env();
  assert.equal((await hook(e, '{}', { 'cf-webhook-auth': 'falsch' })).status, 401);
  assert.equal((await hook(e, '{}', { 'Content-Type': 'text/plain' })).status, 415);
  assert.equal((await hook(e, 'x'.repeat(70000))).status, 413);
  assert.equal((await hook(e, '[1]')).status, 400);
  const body = JSON.stringify({ name: 'Budget', text: 'Budget-Alarm', alert_type: 'billing_usage_alert', ts: 1764000000, data: { geheim: 'nicht speichern' } });
  const r = await hook(e, body);
  assert.equal(r.status, 202);
  const { id } = await r.json();
  const gespeichert = e.QUEUE.m.get('evt:' + id);
  assert.ok(gespeichert && !gespeichert.includes('nicht speichern'));
  const evts = await (await mcp.fetch(new Request(U + '/agent/events', { headers: { 'X-Agent-Token': 'agent-geheim' } }), e)).json();
  assert.equal(evts[0].typ, 'billing_usage_alert');
  const ack = await (await mcp.fetch(new Request(U + '/agent/events/ack', { method: 'POST',
    headers: { 'X-Agent-Token': 'agent-geheim', 'Content-Type': 'application/json' }, body: JSON.stringify({ ids: [id, '../x'] }) }), e)).json();
  assert.equal(ack.geloescht, 1);
  assert.equal(e.QUEUE.m.size, 0);
});

test('Gateway: Weiterleitung an MCP, KI-Proxy gesperrt ohne Konfiguration', async () => {
  const MCP = { async fetch(req) { return new Response('mcp:' + new URL(req.url).pathname); } };
  assert.equal(await (await gateway.fetch(new Request(U + '/webhooks/cloudflare', { method: 'POST' }), { MCP })).text(), 'mcp:/webhooks/cloudflare');
  assert.equal((await gateway.fetch(new Request(U + '/v1/x/lana-ai-gateway/openai/chat'), { MCP })).status, 503);
});

test('Gateway: KI-Proxy nur mit Lana-Token, eigener Pfad, Header entfernt, CORS begrenzt', async () => {
  const prefix = '/v1/konto/lana-ai-gateway/';
  const e = { MCP: {}, AUTH, AI_GATEWAY_PATH_PREFIX: prefix };
  const gesehen = [];
  const altesFetch = globalThis.fetch;
  globalThis.fetch = async req => { gesehen.push(req); return new Response('{"ok":true}', { headers: { 'Access-Control-Allow-Origin': '*' } }); };
  try {
    assert.equal((await gateway.fetch(new Request(U + '/v1/fremd/gw/openai'), e)).status, 404);
    assert.equal((await gateway.fetch(new Request(U + prefix + 'openai/chat'), e)).status, 401);
    assert.equal((await gateway.fetch(new Request(U + prefix + 'openai/chat', { headers: { 'X-Lana-Token': 'falsch' } }), e)).status, 401);
    const r = await gateway.fetch(new Request(U + prefix + 'openai/chat?x=1', { method: 'POST', body: '{}',
      headers: { 'X-Lana-Token': 'gut', Authorization: 'Bearer anbieter', Origin: 'https://boese.example' } }), e);
    assert.equal(r.status, 200);
    assert.equal(r.headers.get('Access-Control-Allow-Origin'), null);
    assert.equal(gesehen.length, 1);
    assert.equal(gesehen[0].url, 'https://gateway.ai.cloudflare.com' + prefix + 'openai/chat?x=1');
    assert.equal(gesehen[0].headers.get('X-Lana-Token'), null);
    assert.equal(gesehen[0].headers.get('Authorization'), 'Bearer anbieter');
    const ok = await gateway.fetch(new Request(U + prefix + 'openai/chat', { headers: { 'X-Lana-Token': 'gut', Origin: 'https://lana-ki.de' } }), e);
    assert.equal(ok.headers.get('Access-Control-Allow-Origin'), 'https://lana-ki.de');
  } finally {
    globalThis.fetch = altesFetch;
  }
});
