/** Everything the server reads from the environment, parsed once. */

const str = (key: string, fallback = ""): string =>
  (process.env[key] ?? "").trim() || fallback;

const num = (key: string, fallback: number): number => {
  const n = Number(process.env[key]);
  return Number.isFinite(n) && process.env[key]?.trim() ? n : fallback;
};

const bool = (key: string, fallback = false): boolean => {
  const v = str(key).toLowerCase();
  return v ? v === "true" || v === "1" || v === "yes" : fallback;
};

const list = (key: string): string[] =>
  str(key)
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);

export interface CreditPack {
  id: string;
  credits: number;
  price_inr: number;
}

function packs(): CreditPack[] {
  try {
    const parsed = JSON.parse(str("CREDIT_PACKS", "[]"));
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

export const config = {
  port: num("PORT", 8787),
  /** Public address of the app, used in invite links. */
  publicUrl: str("PUBLIC_URL", "https://plico.live"),
  corsOrigins: str("CORS_ORIGINS", "*"),

  project: str("GCP_PROJECT", "dharam-live"),
  location: str("GCP_LOCATION", "global"),
  textModel: str("TEXT_MODEL", "gemini-3.7-flash"),
  ttsModel: str("TTS_MODEL", "gemini-3.8-flash-tts"),
  /** Quick intent checks on short phrases: speed matters more than depth. */
  chatModel: str("CHAT_MODEL", "gemini-3.5-flash-lite"),
  gcloudConfig: str("GCLOUD_CONFIG"),
  /** "low" or "high"; "default" leaves it to the model. Low halves cost and latency. */
  thinkingLevel: str("THINKING_LEVEL", "low"),

  /** USD per 1M tokens. Defaults are Vertex AI rates valid to 31 Dec 2026. */
  prices: {
    usdToInr: num("USD_TO_INR", 85),
    text: {
      inputPer1M: num("PRICE_TEXT_INPUT_PER_1M", 0.75),
      outputPer1M: num("PRICE_TEXT_OUTPUT_PER_1M", 3.75),
      audioOutPer1M: 0,
    },
    /** CHAT_MODEL (flash-lite), used for quick checks on short phrases. */
    chat: {
      inputPer1M: num("PRICE_CHAT_INPUT_PER_1M", 0.3),
      outputPer1M: num("PRICE_CHAT_OUTPUT_PER_1M", 2.5),
      audioOutPer1M: 0,
    },
    tts: {
      inputPer1M: num("PRICE_TTS_INPUT_PER_1M", 0.5),
      outputPer1M: num("PRICE_TTS_INPUT_PER_1M", 0.5),
      audioOutPer1M: num("PRICE_TTS_AUDIO_OUTPUT_PER_1M", 9),
    },
  },
  /** Append-only JSONL of every priced call. Empty disables it. */
  usageLog: str("USAGE_LOG", "usage.jsonl"),

  databaseUrl: str("DATABASE_URL"),

  accounts: {
    /** Credits are metered: a call costing this many US dollars uses one credit. */
    usdPerCredit: num("USD_PER_CREDIT", 0.005),
    lowBalance: num("CREDITS_LOW_BALANCE", 3),
    signupBonus: num("SIGNUP_BONUS_CREDITS", 40),
    signupBonusLimit: num("SIGNUP_BONUS_LIMIT", 100),
    referralReferrer: num("REFERRAL_REFERRER_CREDITS", 10),
    referralNewUser: num("REFERRAL_NEW_USER_CREDITS", 10),
    referralWindowDays: num("REFERRAL_APPLY_WINDOW_DAYS", 7),
    referralMaxPerUser: num("REFERRAL_MAX_PER_USER", 50),
    sessionSecret: str("SESSION_SECRET"),
    /** OAuth client IDs whose Google ID tokens we accept (web, iOS, Android). */
    googleClientIds: list("GOOGLE_CLIENT_IDS"),
    googleWebClientId: str("GOOGLE_WEB_CLIENT_ID"),
    googleIosClientId: str("GOOGLE_IOS_CLIENT_ID"),
    /** Email-only sign-in for local testing. Never enable in production. */
    devAuth: bool("DEV_AUTH"),
    /** One email + password account for app reviewers (Razorpay). Sign-in only. */
    reviewEmail: str("REVIEW_LOGIN_EMAIL").toLowerCase(),
    reviewPassword: str("REVIEW_LOGIN_PASSWORD"),
  },

  /**
   * Stops new Gemini calls once today's real spend (IST) reaches this many US
   * dollars, so a fixed cloud budget lasts. 0 disables it.
   */
  dailySpendCapUsd: num("DAILY_SPEND_CAP_USD", 0),

  /** Typical class cost, used for the green-room estimate. */
  estimateUsd: {
    voice: num("CLASS_ESTIMATE_USD_VOICE", 0.07),
    text: num("CLASS_ESTIMATE_USD_TEXT", 0.022),
  },

  payments: {
    provider: str("PAYMENTS_PROVIDER", "razorpay"),
    enabled: Boolean(str("RAZORPAY_KEY_ID") && str("RAZORPAY_KEY_SECRET")),
    keyId: str("RAZORPAY_KEY_ID"),
    keySecret: str("RAZORPAY_KEY_SECRET"),
    /** Set when the Razorpay webhook for /api/payments/webhook is configured. */
    webhookSecret: str("RAZORPAY_WEBHOOK_SECRET"),
    packs: packs(),
  },
};

/** Real dollars to credits, for display and estimates. */
export const toCredits = (usd: number) => usd / config.accounts.usdPerCredit;
