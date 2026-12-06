#!/usr/bin/env bash
# Deploys the Plico API (and the web app in ./web) to Cloud Run in dharam-live.
#
# Uses the "dharam" gcloud configuration so your default gcloud account and
# project are never touched.
#
# One-time setup (secrets live in Secret Manager, never in this script):
#   printf '%s' "postgresql://plico:...@...neon.tech/plico?sslmode=require" \
#     | gcloud secrets create plico-database-url --data-file=-
#   openssl rand -hex 32 | tr -d '\n' | gcloud secrets create plico-session-secret --data-file=-
#   gcloud iam service-accounts create plico-api
#   # plico-api needs roles/aiplatform.user on the project (Gemini) and
#   # roles/secretmanager.secretAccessor on each of the two secrets above.
#
# Google sign-in clients live in the separate "plico-live" project, so the
# consent screen says Plico. Override the default below with:
#   GOOGLE_WEB_CLIENT_ID=... GOOGLE_ANDROID_CLIENT_ID=... ./deploy.sh
set -euo pipefail

# Live interviews: SERVICE=plico-live REGION=asia-south1 ./deploy.sh puts the same server next to
# Gemini Live in Mumbai. --timeout 3600 because a WebSocket lives as long as its request.
#
# Signup bonus: 100 credits (about an hour of practice) for the first 100 users.
# The limit is 101 because the owner signs up first and is not counted.
# Credit packs shown in the app (prices in rupees, taxes included).
PACKS='[{"id":"starter","credits":30,"price_inr":49},{"id":"regular","credits":90,"price_inr":99},{"id":"pro","credits":200,"price_inr":199}]'

# Live payments need plico.live approved on the Razorpay account and a webhook for
# plico.live. Until then deploy with payments off ("coming soon" in the app).
PAYMENTS_LIVE="${PAYMENTS_LIVE:-0}"
SECRETS="DATABASE_URL=plico-database-url:latest,SESSION_SECRET=plico-session-secret:latest,DESK_KEY=plico-desk-key:latest"
if [ "$PAYMENTS_LIVE" = "1" ]; then
  SECRETS="$SECRETS,RAZORPAY_KEY_ID=dharam-razorpay-key-id:latest,RAZORPAY_KEY_SECRET=dharam-razorpay-key-secret:latest,RAZORPAY_WEBHOOK_SECRET=plico-razorpay-webhook-secret:latest"
fi

export CLOUDSDK_ACTIVE_CONFIG_NAME="${GCLOUD_CONFIG:-dharam}"
PROJECT="${GCP_PROJECT:-dharam-live}"
REGION="${REGION:-asia-southeast1}"  # Singapore, next to the Neon database
SERVICE="${SERVICE:-plico-api}"

WEB="${GOOGLE_WEB_CLIENT_ID:-834521624841-hb1uqe4l9mketnpq306jf0aa769mb4mr.apps.googleusercontent.com}"
IOS="${GOOGLE_IOS_CLIENT_ID:-}"
ANDROID="${GOOGLE_ANDROID_CLIENT_ID:-}"
# Every client whose ID tokens the API accepts.
CLIENT_IDS=$(printf '%s,%s,%s' "$WEB" "$IOS" "$ANDROID" | sed 's/^,*//; s/,*$//; s/,,*/,/g')

cd "$(dirname "$0")"

# ^|^ makes '|' the env-var separator, so values may contain ',' and '@'.
gcloud run deploy "$SERVICE" \
  --project "$PROJECT" \
  --region "$REGION" \
  --source . \
  --allow-unauthenticated \
  --service-account "plico-api@${PROJECT}.iam.gserviceaccount.com" \
  --memory 512Mi \
  --cpu 1 \
  --concurrency 40 \
  --max-instances 3 \
  --timeout 3600 \
  --session-affinity \
  ${CPU_ALWAYS:+--no-cpu-throttling} \
  --set-secrets "$SECRETS" \
  --set-env-vars "^|^GCP_PROJECT=$PROJECT|GCP_LOCATION=global|GCLOUD_CONFIG=|USAGE_LOG=|THINKING_LEVEL=low|DAILY_SPEND_CAP_USD=${DAILY_SPEND_CAP_USD:-1.5}|SIGNUP_BONUS_CREDITS=${SIGNUP_BONUS_CREDITS:-100}|SIGNUP_BONUS_LIMIT=${SIGNUP_BONUS_LIMIT:-101}|REFERRAL_REFERRER_CREDITS=${REFERRAL_REFERRER_CREDITS:-10}|REFERRAL_NEW_USER_CREDITS=${REFERRAL_NEW_USER_CREDITS:-10}|GOOGLE_CLIENT_IDS=$CLIENT_IDS|GOOGLE_WEB_CLIENT_ID=$WEB|GOOGLE_IOS_CLIENT_ID=$IOS|DEV_AUTH=false|PUBLIC_URL=${PUBLIC_URL:-https://plico.live}|ADMIN_KEY=${ADMIN_KEY:-}|CREDIT_PACKS=$PACKS|GUEST_CREDITS=${GUEST_CREDITS:-50}|DEMO_ENROL=${DEMO_ENROL:-false}|RECORDINGS_BUCKET=${RECORDINGS_BUCKET:-dharam-live-plico-recordings}"

URL=$(gcloud run services describe "$SERVICE" --project "$PROJECT" --region "$REGION" --format 'value(status.url)')
echo
echo "API: $URL"
