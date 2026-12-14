const { test, before, after } = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const handleRequest = require('../src/app');

const server = http.createServer(handleRequest);
let base;

before(async () => {
  await new Promise((resolve) => server.listen(0, resolve));
  base = `http://localhost:${server.address().port}`;
});
after(() => server.close());

test('GET /health returns 200', async () => {
  const res = await fetch(`${base}/health`);
  assert.strictEqual(res.status, 200);
});

test('GET / returns message', async () => {
  const res = await fetch(`${base}/`);
  const body = await res.json();
  assert.strictEqual(body.message, 'Hello from DevOps Task!')
});
test('GET /metrics exposes Prometheus metrics', async () => {
  const res = await fetch(`${base}/metrics`);
  const body = await res.text();

  assert.strictEqual(res.status, 200);
  assert.match(body, /http_requests_total/);
  assert.match(body, /http_request_errors_total/);
  assert.match(body, /http_request_duration_seconds/);
});

test('GET unknown route returns 404', async () => {
  const res = await fetch(`${base}/abc`);
  assert.strictEqual(res.status, 404);
});