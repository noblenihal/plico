#!/usr/bin/env bash
# Builds the Plico web app into server/web and deploys it with the API to Cloud Run.
# Usage: ./release.sh   (ADMIN_KEY comes from server/.env or the environment)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
API=${API_BASE:-https://plico.live}

cd "$ROOT/app"
flutter build web --release --pwa-strategy=none -o ../server/web

cd "$ROOT/server"
ADMIN_KEY=${ADMIN_KEY:-$(grep '^ADMIN_KEY=' .env 2>/dev/null | cut -d= -f2)} ./deploy.sh
echo "Plico: $API"
