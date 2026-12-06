#!/usr/bin/env bash
# Builds the Plico web app into server/web and deploys it with the API to Cloud Run, twice:
#   plico-live (Mumbai, next to Gemini Live): live calls connect here (LIVE_BASE)
#   plico-api  (Singapore, next to the database): what plico.live serves
# Same build and settings on both, so plico.live never falls behind.
# Usage: ./release.sh   (ADMIN_KEY comes from server/.env or the environment)
#        ONLY=plico-live ./release.sh   deploys one of them
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
API=${API_BASE:-https://plico.live}
LIVE=${LIVE_BASE:-https://plico-live-2jflqnzbuq-el.a.run.app}

# The landing page (site/) at /, the Flutter app under /app/, policy pages at the root.
rm -rf "$ROOT/server/web"
cd "$ROOT/app"
flutter build web --release --pwa-strategy=none --base-href /app/ --dart-define=LIVE_BASE="$LIVE" -o ../server/web/app
cp -R "$ROOT/site/." "$ROOT/server/web/"
cp web/terms.html web/privacy.html web/refunds.html web/shipping.html web/contact.html "$ROOT/server/web/"

cd "$ROOT/server"
export ADMIN_KEY=${ADMIN_KEY:-$(grep '^ADMIN_KEY=' .env 2>/dev/null | cut -d= -f2)}
# Reports are written in the background after the response, so the CPU must stay on.
export CPU_ALWAYS=1
export DEMO_ENROL=${DEMO_ENROL:-true}
export GUEST_CREDITS=${GUEST_CREDITS:-500}
export DAILY_SPEND_CAP_USD=${DAILY_SPEND_CAP_USD:-5}
if [ "${ONLY:-}" != "plico-api" ]; then SERVICE=plico-live REGION=asia-south1 ./deploy.sh; fi
if [ "${ONLY:-}" != "plico-live" ]; then SERVICE=plico-api REGION=asia-southeast1 ./deploy.sh; fi
echo "Plico: $API  (live calls: $LIVE)"
