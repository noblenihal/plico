FROM node:24-slim AS build
WORKDIR /app
COPY package.json package-lock.json ./
# npm install, not ci: npm leaves other platforms' optional native packages out
# of the lockfile (npm/cli#4828), which makes `npm ci` refuse to run on Linux.
RUN npm install --no-audit --no-fund
COPY tsconfig.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev

FROM node:24-slim
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
COPY package.json ./
# The Flutter web build (copied into server/web before deploying).
COPY web ./web
# Cloud Run sets PORT; the service account signs Vertex calls (no GCLOUD_CONFIG).
CMD ["node", "dist/index.js"]
