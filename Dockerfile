# syntax=docker/dockerfile:1

# ---------- base ----------
# Debian (glibc), not Alpine: @ffmpeg-installer and the yt-dlp binary both
# need glibc.
FROM node:22-bookworm-slim AS base
# python3 (3.11 on bookworm) is needed at INSTALL time too: youtube-dl-exec's
# preinstall check fails without it. yt-dlp also runs on it at runtime.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && corepack enable
WORKDIR /app

# ---------- deps ----------
FROM base AS deps
# pnpm-workspace.yaml holds the allowBuilds list, so it must be copied or the
# install fails with ERR_PNPM_IGNORED_BUILDS. youtube-dl-exec downloads the
# yt-dlp binary in its postinstall.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile

# ---------- build ----------
FROM deps AS builder
COPY . .

# NEXT_PUBLIC_* values are baked into the bundle at build time.
# The app does `new URL(NEXT_PUBLIC_SITE_URL)`, so it must NEVER be an empty
# string (the build crashes with "Invalid URL"). Change the default below to
# your real address, e.g. https://your-app.koyeb.app or https://yourdomain.com
ARG NEXT_PUBLIC_SITE_URL="http://localhost:3000"
ENV NEXT_PUBLIC_SITE_URL=$NEXT_PUBLIC_SITE_URL \
    NEXT_TELEMETRY_DISABLED=1

# Plain `next build` (Node server), NOT `cf:build` (static export for Cloudflare).
RUN pnpm build

# ---------- runtime ----------
FROM base AS runner
# ffmpeg: slideshow rendering / audio / merging. (python3 comes from base.)
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg curl \
 && rm -rf /var/lib/apt/lists/*

ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=3000 \
    HOSTNAME=0.0.0.0

COPY --from=builder --chown=node:node /app/package.json ./package.json
COPY --from=builder --chown=node:node /app/next.config.ts ./next.config.ts
COPY --from=builder --chown=node:node /app/node_modules ./node_modules
COPY --from=builder --chown=node:node /app/.next ./.next
COPY --from=builder --chown=node:node /app/public ./public
COPY --from=builder --chown=node:node /app/cloudflare/stubs ./cloudflare/stubs

USER node
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://127.0.0.1:3000/api/health || exit 1

# Call next directly: pnpm/corepack would try to download itself at runtime.
CMD ["node_modules/.bin/next", "start", "-H", "0.0.0.0", "-p", "3000"]
