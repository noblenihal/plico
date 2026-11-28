# Releasing a test build

What has to exist before friends can sign in and teach a class.

| Piece | Status |
|---|---|
| Gemini on Vertex AI (`dharam-live`) | Done |
| Database: Neon project `dhrm`, branch `production`, database `classclass`, role `classclass` (no access to Dharam's data) | Done |
| Android release signing key (`app/android/keys/`, gitignored) | Done |
| Google sign-in OAuth clients | **You**, step 1 |
| API on Cloud Run | Live at https://classclass-api-2jflqnzbuq-as.a.run.app (Singapore) |
| Domain `plico.live` | Step 1b |
| Android APK | Step 3 |
| iPhone | Step 4 |

Back up `app/android/keys/classclass-release.jks` and `app/android/key.properties` somewhere safe.
Every future Android update must be signed with the same key.

## 1. Google sign-in (Google Cloud console, signed in as support@dharam.live)

Open the console for project **dharam-live** → **Google Auth Platform**.

1. **Branding:** set the app name to *Plico* and the user support email to support@dharam.live.
2. **Audience:** choose *External*. Then either:
   - **Publish app.** We only ask for name, email and photo, which Google doesn't need to review. Anyone can sign in.
   - Or stay in *Testing* and add each friend's Gmail under *Test users* (up to 100).
3. **Clients → Create client**, three times:

   | Type | Name | Settings |
   |---|---|---|
   | Web application | Plico Web | Authorized JavaScript origins: `http://localhost:8790` (plus the web URL later) |
   | Android | Plico Android | Package name `live.classclass.classclass`, SHA-1 `E0:EE:81:F0:FC:9D:8E:38:CF:0E:68:45:A6:FE:F7:CE:56:7B:DD:31` |
   | iOS | Plico iOS | Bundle ID `live.classclass.classclass` |

4. Send the three **client IDs** (they end in `.apps.googleusercontent.com`). They are not secrets.

## 1b. Domain: plico.live

1. **DNS:** add `plico.live` to Cloudflare (same account as `dharam.live`) and set Cloudflare's two
   nameservers at the registrar.
2. **Verify with Google** as support@dharam.live: Search Console → Add property → Domain →
   `plico.live`. Add the TXT record in Cloudflare, then click Verify.
3. **Map it to Cloud Run:**
   `gcloud beta run domain-mappings create --service classclass-api --domain plico.live --region asia-southeast1`
   It prints DNS records. Add them in Cloudflare as **DNS only (grey cloud)** until the certificate is issued.
4. **Sign-in:** add `https://plico.live` to the Web OAuth client's Authorized JavaScript origins.

## 2. API on Cloud Run

`server/deploy.sh` documents the two one-time secrets and the IAM roles. Then:

```bash
GOOGLE_WEB_CLIENT_ID=… GOOGLE_IOS_CLIENT_ID=… GOOGLE_ANDROID_CLIENT_ID=… ./server/deploy.sh
```

- **Daily spend cap:** $1.50, about ₹127 a day of the shared credit.
- **Dev sign-in:** off in production.

## 3. Android APK

```bash
cd app
flutter build apk --release --dart-define=API_BASE=<Cloud Run URL>
# → build/app/outputs/flutter-apk/app-release.apk
```

Share the file. Friends allow "install unknown apps" for their browser or WhatsApp the first time.

## 4. iPhone

- **No Apple Developer account:**
    - Xcode can install the app on an iPhone plugged into this Mac, signed with a free Apple ID.
    - The app stops opening after 7 days and has to be reinstalled. A free account covers about 3 devices.
    - Friends can also sideload an unsigned `.ipa` themselves with Sideloadly and their own Apple ID, with the same 7-day limit.
- **With an Apple Developer account ($99/yr):** use TestFlight. You send an install link, the build lasts 90 days, and you can have up to 10,000 testers.
- **Either way:** add the iOS client ID's reversed form as a URL scheme in `ios/Runner/Info.plist` for Google sign-in.

## Before inviting friends

Delete the test accounts so they don't use up first-100 bonus spots:

```sql
-- in the Neon classclass database
truncate ledger, users; alter sequence signup_seq restart;
```

## Turning on payments (Razorpay)

Plico uses Dharam's Razorpay account (same business). The app already has
checkout built in; payments stay "coming soon" until the server is deployed with
`PAYMENTS_LIVE=1`. No new app version is needed.

1. **Razorpay dashboard → Account & Settings → Website and app details:** add
   `https://plico.live` and wait for approval. Razorpay checks the site has
   pricing and a refund policy (both on `/terms.html`) and contact details.
2. **Webhook secret** (once):
   ```bash
   openssl rand -hex 24 | tr -d '\n' | gcloud secrets create classclass-razorpay-webhook-secret \
     --project dharam-live --replication-policy=automatic --data-file=-
   ```
3. **Let the API read the keys** (once): grant `classclass-api@dharam-live.iam.gserviceaccount.com`
   `roles/secretmanager.secretAccessor` on `dharam-razorpay-key-id`,
   `dharam-razorpay-key-secret` and `classclass-razorpay-webhook-secret`.
4. **Razorpay dashboard → Webhooks → Add:** URL `https://plico.live/api/payments/webhook`,
   events `payment.captured` and `order.paid`, secret = the value from step 2
   (`gcloud secrets versions access latest --secret classclass-razorpay-webhook-secret --project dharam-live | pbcopy`).
5. Set `PAYMENTS_LIVE` in `server/deploy.sh` to default to `1`, and deploy.

Dharam's webhook ignores Plico payments and Plico's ignores Dharam's.
Purchases are in the `payments` table; credits are added once per order (ledger kind `purchase`).

### Reviewer account (Razorpay website review)

`review@plico.live` signs in with email + password ("Sign in with email" under
the Google button). That one account only; nobody can sign up this way. The password
is the `classclass-review-password` secret:

```bash
gcloud secrets versions access latest --secret classclass-review-password --project dharam-live | pbcopy
```

To switch it off after approval, remove `REVIEW_LOGIN_*` from `server/deploy.sh` and deploy.
