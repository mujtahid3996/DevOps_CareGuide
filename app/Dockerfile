# Stage 1: শুধু production dependency install
FROM node:24.14.0-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# Stage 2: চালানোর image
FROM node:24.14.0-alpine
ARG APP_VERSION=1.0.0
LABEL org.opencontainers.image.title="devops-careguide" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.source="https://github.com/mujtahid3996/DevOps_CareGuide"
ENV NODE_ENV=production PORT=8080 APP_VERSION=${APP_VERSION}
WORKDIR /app
# Patch OpenSSL CVE and remove npm (not needed at runtime)
# hadolint ignore=DL3017
RUN apk upgrade --no-cache libssl3 libcrypto3 \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
       /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
USER node
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:${PORT}/health || exit 1
CMD ["node", "src/server.js"]