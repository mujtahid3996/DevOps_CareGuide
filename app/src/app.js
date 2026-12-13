const { APP_VERSION } = require('./config');
const { log } = require('./logger');
const { register, record } = require('./metrics');

const KNOWN_ROUTES = ['/', '/health', '/metrics'];

function sendJson(res, status, payload) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(payload));
}

async function handleRequest(req, res) {
  const start = process.hrtime.bigint();
  const method = req.method;
  const path = req.url.split('?')[0];

  // response পাঠানো শেষ হলে মাপা আর লগ করা
  res.on('finish', () => {
    const seconds = Number(process.hrtime.bigint() - start) / 1e9;
    const route = KNOWN_ROUTES.includes(path) ? path : 'other';
    record(method, route, res.statusCode, seconds);
    log('info', 'request completed', {
      method, path, status: res.statusCode,
      duration_ms: Math.round(seconds * 1000),
    });
  });

  res.setHeader('X-App-Version', APP_VERSION);

  if (method === 'GET' && path === '/') {
    sendJson(res, 200, { message: 'Hello from DevOps Task!', status: 'running', version: APP_VERSION });
  } else if (method === 'GET' && path === '/health') {
    sendJson(res, 200, { status: 'ok' });
  } else if (method === 'GET' && path === '/metrics') {
    res.writeHead(200, { 'Content-Type': register.contentType });
    res.end(await register.metrics());
  } else {
    sendJson(res, 404, { error: 'Not Found' });
  }
}

module.exports = handleRequest;