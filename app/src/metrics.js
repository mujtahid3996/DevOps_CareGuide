const client = require('prom-client');

const register = new client.Registry();
const labelNames = ['method', 'route', 'status'];

const requestsTotal = new client.Counter({
  name: 'http_requests_total', help: 'Total HTTP requests',
  labelNames, registers: [register],
});
const errorsTotal = new client.Counter({
  name: 'http_request_errors_total', help: 'Total 5xx responses',
  labelNames, registers: [register],
});
const duration = new client.Histogram({
  name: 'http_request_duration_seconds', help: 'Request latency in seconds',
  labelNames, registers: [register],
});

function record(method, route, status, seconds) {
  const labels = { method, route, status };
  requestsTotal.inc(labels);
  if (status >= 500) errorsTotal.inc(labels);
  duration.observe(labels, seconds);
}

module.exports = { register, record };