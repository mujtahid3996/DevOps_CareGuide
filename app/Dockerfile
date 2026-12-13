# Build stage
FROM node:24-alpine AS builder
WORKDIR /app
COPY package*.json ./
RUN npm ci --only=production

# Run stage
FROM node:24-alpine
WORKDIR /app
COPY --from=builder /app/node_modules ./node_modules
COPY . .
ENV PORT=8080
ENV LOG_LEVEL=info
ENV APP_ENV=production
EXPOSE 8080
CMD ["node", "src/server.js"]