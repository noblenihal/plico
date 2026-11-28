# Plico

Teach a topic to a class of AI students on a Meet-style voice call. They raise
their hands about what you skipped, got wrong or left vague. The hands still up
when you end the class are your grade.

```
app/      Flutter app (Android, iOS, web)
server/   API: Gemini on Vertex AI, cost tracking (TypeScript, Hono)
assets/   Student portraits
```

## Run it locally

```bash
# 1. API — uses the "dharam" gcloud configuration for Vertex AI
cd server
cp .env.example .env        # then fill in what you need
npm install
npm run dev                 # http://localhost:8787

# 2. App
cd ../app
flutter pub get
flutter run                 # iOS simulator / Android emulator / Chrome
```

The app finds the API at `localhost:8787` (`10.0.2.2:8787` on the Android
emulator). Point it elsewhere with `--dart-define=API_BASE=https://…`.

## How a class works

1. **Topic**: `/api/topic` checks it can be taught and lists the concepts a
   full explanation covers.
2. **Explain**: by voice (the phone's own speech recogniser, so no credits) or by typing.
3. **Hands up**: `/api/doubts` gives each student their own queue of doubts,
   in their personality's style.
4. **Answer**: `/api/judge` decides if the student is satisfied, writes a
   narrower follow-up if not, and lists other students' doubts your answer
   also cleared.
5. **Report**: `/api/summary` writes the coaching note.

Student lines are spoken with Gemini TTS through `GET /api/tts`, fetched ahead
of time so they play without a wait.

## Voice and text

Two independent switches, both in the green room and in the call:

- **You**: Voice (mic) or Type
- **Students**: Voice or Chat only. Chat only skips TTS and saves credits.

## Credits and real cost

- **What the app charges:** credit prices per action live in `server/.env`. The
  app reads them from `GET /api/config`.
- **What it really costs:** every Vertex call is priced from its token usage.
    - `GET /api/usage` totals the cost per route and per class session, in USD and INR.
    - `GET /api/usage?session=<id>` gives one class.
    - Each call is also appended to `server/usage.jsonl`.
- **Payments:** the variables are left as placeholders in `server/.env.example`.

Measured on 25 Nov 2026 with `THINKING_LEVEL=low`, a typical class costs
about ₹2.5 of Gemini usage.

## Tests

```bash
cd app && flutter test                       # class logic
cd app && flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/class_e2e_test.dart -d <device>   # real class, Hindi
```

## Deploy the API

```bash
cd server && ./deploy.sh     # Cloud Run, project dharam-live
```
