const http = require('node:http');
const { PORT, APP_ENV, APP_VERSION } = require('./config');
const { log } = require('./logger');
const handleRequest = require('./app');

const server = http.createServer(handleRequest);

let isShuttingDown = false;

function gracefulShutdown(signal) {
  if (isShuttingDown) return;
  isShuttingDown = true;
  log('info', `Received ${signal}, starting graceful shutdown...`);
  server.close(() => {
    log('info', 'Server closed, exiting process');
    process.exit(0);
  });
  // Force exit if connections do not drain within 10 seconds
  setTimeout(() => {
    log('warn', 'Forced shutdown after timeout');
    process.exit(1);
  }, 10000);
}

process.on('SIGTERM', () => gracefulShutdown('SIGTERM'));
process.on('SIGINT', () => gracefulShutdown('SIGINT'));

server.listen(PORT, () => {
  log('info', 'Server started', { port: PORT, env: APP_ENV, version: APP_VERSION });
});