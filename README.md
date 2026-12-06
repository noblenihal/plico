# Plico

Rehearse your exact interview, out loud, with an AI panel. Name the role, add
your CV and the job description, pick the round, and a panel of interviewers
asks, follows up and pushes back on a hands-free voice call. In English, Hindi
or Hinglish.

**Live:** https://plico.live

## How to test

1. Open https://plico.live and click **Start a mock interview**.
2. Click **Continue as guest**. You get 50 free credits, about half an hour of
   interview with spoken voices, and no sign-up. (Signing in with Google works
   too: the first 100 accounts get 100 credits.)
3. Type the role, for example `SDE-2 Backend at Zestpay`. Optionally use
   **Add CV** (PDF, Word or text) and **Add job description**.
4. Pick a **Round**: **DSA** shows the shared board; **HR and culture fit**
   is a conversation.
5. Optional: **Choose your panel** for a ready-made panel (PSU board, startup
   founder, US big-tech loop, one-on-one) or to edit the interviewers.
6. Click **Start interview**, then **Join now**, and allow the microphone.
7. The lead interviewer introduces the panel and asks the opening question.
   Answer out loud; a pause of about 3 seconds sends your answer. Prefer to
   type? Choose **Type** before you join.
8. In a coding, design or case round, the problem appears on the board. Click
   into it to write, then tap **Done**.
9. End the call with the red button. **Get my report** shows each question, how
   your answer landed and what to prepare next.

Chrome or Edge on a laptop works best.

## What's inside

```
app/      Flutter app: the web app at plico.live/app (also builds for Android and iOS)
server/   API on Cloud Run: TypeScript and Hono, Gemini on Vertex AI, Neon Postgres
site/     The landing page at plico.live (static HTML and CSS)
assets/   Interviewer portraits
design/   Brand, portrait sources, deck sources
```

## How an interview works

1. **Prepare:** `/api/material` reads an uploaded CV or job description;
   `/api/topic` turns the role, CV and job description into what to probe.
2. **Open:** the lead introduces the panel and asks for a self-introduction
   grounded in your CV (`/api/doubts`).
3. **Ask:** `/api/doubts` gives each interviewer questions in their own style for
   the chosen round. Board rounds put the problem on the shared board.
4. **Judge:** your voice is transcribed (`/api/transcribe`), then `/api/judge`
   decides whether the answer landed, reacts (satisfied, confused, not
   convinced, annoyed, or a rare hint) and writes a follow-up.
5. **Report:** `/api/summary`, only when you ask for it.

Interviewer lines are spoken with Gemini TTS (`/api/tts`), fetched a turn ahead
so they play without a wait.

## Credits and real cost

- **Free credits:** the first `SIGNUP_BONUS_LIMIT` Google accounts get
  `SIGNUP_BONUS_CREDITS`; a guest gets `GUEST_CREDITS` (50), with at most
  `GUESTS_PER_IP_PER_DAY` (3) guest sessions per IP address a day.
- **Usage:** 100 credits is about an hour with spoken voices; with the panel in
  text it is about a third of that.
- **Real cost:** every Vertex call is priced from its token usage.
  `GET /api/usage` totals it per route and per session, in USD and INR.
  `DAILY_SPEND_CAP_USD` bounds the worst case.

## Run it locally

```bash
# 1. API: uses the "dharam" gcloud configuration for Vertex AI
cd server
cp .env.example .env        # fill in DATABASE_URL and SESSION_SECRET
npm install
npm run dev                 # http://localhost:8787

# 2. App
cd ../app
flutter pub get
flutter run -d chrome
```

The app finds the API at `localhost:8787` (`10.0.2.2:8787` on the Android
emulator). Point it elsewhere with `--dart-define=API_BASE=https://…`.
`DEV_AUTH=true` in `server/.env` adds a developer sign-in for local testing.

## Tests

```bash
cd app && flutter test        # interview flow
cd server && npm test         # prompts; the database tests need a local Postgres
```

## Deploy

```bash
./release.sh                  # builds the web app and landing page, deploys to Cloud Run (dharam-live)
```
