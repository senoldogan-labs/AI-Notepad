import { z } from "zod";
import { recordAIConsent, requireAIConsent } from "./aiConsent";
import { runAfterResponse } from "./background";
import { appleAuthorizationCodeSchema, identityTokenSchema, refreshSchema } from "./auth/schemas";
import { storeAppleAuthorizationCode } from "./auth/appleTokens";
import { verifyAppleIdentityToken } from "./auth/apple";
import { verifyGoogleIdentityToken } from "./auth/google";
import { type AccountDeletion, deleteAccount } from "./account";
import { sendWelcomeEmail } from "./email/lifecycle";
import { confirmEmail, readEmailSubscription, rejectEmail, requestEmailOptIn, unsubscribeEmail, unsubscribePageRedirect, withdrawEmail } from "./email/subscriptions";
import { type RevenueCatWebhookResult, handleRevenueCatWebhook, syncAppStoreSubscription } from "./appStore";
import { adminStats, requireAdmin } from "./admin";
import { adminInsights } from "./adminInsights";
import { adminOperations } from "./adminOps";
import { adminTelemetry } from "./adminTelemetry";
import { adminTrends } from "./adminTrends";
import { fetchSiteAnalytics, requireSiteAnalytics } from "./siteAnalytics";
import { adminProduct } from "./adminProduct";
import { adminUserDetail, listAdminUsers, parseAdminUserFilter } from "./adminUsers";
import {
  type ActiveBlog,
  type DecodedBlogImage,
  type BlogPostList,
  type DeletedBlogPost,
  type SavedBlogImage,
  type SavedBlogPost,
  blogImageInputSchema,
  blogImageRequestMaxBytes,
  blogPostInputSchema,
  blogRequestMaxBytes,
  decodeBlogImage,
  deleteBlogPost,
  getBlogPost,
  listBlogPosts,
  parseBlogImageName,
  parseBlogSha,
  parseBlogSlug,
  requireBlog,
  saveBlogImage,
  saveBlogPost,
} from "./blog";
import { requireCloudflareAccess } from "./auth/access";
import {
  type AuthedUser,
  type SessionTokens,
  authenticate,
  authenticateUnlessDeleted,
  logout,
  rotateRefreshToken,
  startSession,
} from "./auth/tokens";
import { verifyTurnstile } from "./auth/turnstile";
import { findOrCreateUser } from "./auth/users";
import { trialIdentityHash } from "./trialLedger";
import { createChallenge, deviceAssertionSchema, registerDevice, verifyDeviceAssertion } from "./attest/devices";
import { type CheckoutRequest, createCheckout, createPlanChange, createPortal, handleStripeWebhook, withdrawSubscription } from "./billing";
import { offeredTiers } from "./tiers";
import { conversionPlatformOf, recordCheckoutCreated } from "./conversion";
import { complimentaryRequestSchema, complimentaryUntilMs, grantComplimentaryAccess, revokeComplimentaryAccess } from "./complimentary";
import {
  type AssistantStorage,
  type Config,
  ConfigError,
  type UsageLimits,
  type RevenueCatWebhookConfig,
  assistantStorageOf,
  type StripeWebhookConfig,
  parseConfig,
  parseRevenueCatWebhookConfig,
  parseStripeWebhookConfig,
} from "./config";
import { type ClientVersions, isFreePlanClient, optionalClientVersions, recordClientVersions, requiredAppVersion } from "./clientVersions";
import { Base64Error, base64Decode, base64Encode, hmacSha256Hex } from "./crypto";
import { declaredLiveStreams, issueDeepgramGrant } from "./deepgram";
import { type DownloadCampaign, type DownloadOrigin, countDownload, downloadCampaignOf, downloadSourceOf, latestMacVersion, referrerHostOf } from "./downloads";
import { type AccountLLMAccess, entitlements, requireAccountLLMAccess, userUsageLimits } from "./entitlements";
import type { Env } from "./env";
import { ApiError, UpstreamError } from "./errors";
import { funnelEventSchema, recordFunnelEvent } from "./funnel";
import { bearerToken, errorResponse, jsonResponse, optionalBearerToken, readBodyBytes, readJsonBody } from "./http";
import { type AcceptedReferral, referralSummary, requireReferral } from "./referrals";
import { clientIpKey } from "./ip";
import { llmBodyLimitBytes } from "./llm/images";
import { llmRequestSchema } from "./llm/request";
import { proxyLLM } from "./llm/proxy";
import { type LLMPurpose, liveLLMPurposes, llmPurposeOf } from "./llm/purpose";
import { errorName, log } from "./log";
import type { MeetingUse } from "./meetingLifecycle";
import { endPauseForAudio } from "./meetingPause";
import {
  type MeetingRow,
  type MeetingStartRequest,
  endMeeting,
  pauseMeeting,
  reprocessMeeting,
  requireUsableMeeting,
  resumeMeeting,
  startMeeting,
} from "./meetings";
import {
  type ReportInput,
  createReport,
  getReport,
  listReports,
  parseReportFilter,
  reportBodyMaxBytes,
  reportSchema,
  reportStatusUpdateSchema,
  setReportStatus,
} from "./reports";
import { failureEvents, meetingFailureCode, recordMeetingFailure, recordOpsEvents } from "./opsEvents";
import { countTelemetryRequest, featureUsageSchema, recordFeatureUsage, recordTelemetryEvents, telemetryEventsSchema } from "./telemetry";
import { dayKey, requireFreeSpendHeadroom, requireSpendHeadroom, requireTrialSpendHeadroom } from "./usage";
import type { RequestContext } from "./platform";
import { cachedTranscriptionResponse, parseTranscribeParams, proxyTranscription } from "./transcribe";
import { routeSync } from "./sync";
import { phoneWebhookPrefix, routePhone, routePhoneWebhook } from "./phone/calls";
import { publicSharePath, readPublicShare, routeShares } from "./shares";
import { keyringOf, routeAssistant } from "./assistant/api";
import { type KeyboardUser, authenticateKeyboard, keyboardAsk, mintKeyboardToken } from "./keyboardAsk";
import {
  type FreeNoteGrant,
  type FreeNoteResponse,
  createFreeNote,
  freeNoteHeader,
  freeNoteRequestSchema,
  freePlanAppliesTo,
  freePlanPricing,
  freePlanUnavailableError,
  requireFreeAccountPurpose,
  requireFreeNotePurpose,
  requireFreePlanAccount,
  requireUsableFreeNote,
} from "./freePlan";
import { removeReviewerAccount, seedReviewerAccount } from "./assistant/reviewer";

/** Küçük JSON gövdeleri için üst sınır. */
const smallBodyBytes: number = 16 * 1024;
/** Stripe webhook gövdesi üst sınırı. */
const webhookBodyBytes: number = 512 * 1024;
/** RevenueCat webhook gövdesi üst sınırı (olay birkaç KB'dir; takma ad listesi uzayabilir). */
const revenueCatWebhookBodyBytes: number = 128 * 1024;

/**
 * Site kaynağından (CORS) çağrılabilen uçlar; geri kalanı yalnızca uygulamadan (bearer, çerezsiz) çağrılır. Yönetici
 * uçları (`/v1/admin/…`) da yalnızca site kaynağına açıktır (`allowedCorsOrigin`).
 */
const webRoutes: ReadonlySet<string> = new Set([
  "/v1/health",
  "/v1/download/mac/version",
  "/v1/auth/apple",
  "/v1/auth/apple/authorization-code",
  "/v1/auth/google",
  "/v1/auth/refresh",
  "/v1/auth/logout",
  "/v1/me",
  "/v1/billing/checkout",
  "/v1/billing/change-plan",
  "/v1/billing/withdraw",
  "/v1/billing/portal",
  "/v1/pricing",
  "/v1/referral",
  "/v1/referral/validate",
  "/v1/reports",
  // The site's click-through pages for the links in our emails (`email/subscriptions.ts`). The one-click unsubscribe
  // from a mail provider has no Origin header and needs no CORS.
  "/v1/email/confirm",
  "/v1/email/not-me",
  "/v1/email/unsubscribe",
]);

/** Yönetici uçlarının ön eki. */
const adminPrefix: string = "/v1/admin/";

/** Her yanıta eklenen güvenlik başlıkları. */
const securityHeaders: Readonly<Record<string, string>> = {
  "strict-transport-security": "max-age=63072000; includeSubDomains; preload",
  "x-content-type-options": "nosniff",
  "x-frame-options": "DENY",
  "referrer-policy": "no-referrer",
  "content-security-policy": "default-src 'none'; frame-ancestors 'none'",
  "cross-origin-resource-policy": "same-site",
  "permissions-policy": "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
  // The API has no pages for search engines: its 401/404 answers must not show up as "not indexed" reasons in Search Console.
  "x-robots-tag": "noindex, nofollow",
};

/** Yanıta güvenlik başlıklarını ve (izinli kaynaktan gelen web isteğinde) CORS başlıklarını ekler. */
function finalizeResponse(response: Response, corsOrigin: string | null): Response {
  const headers: Headers = new Headers(response.headers);
  for (const [name, value] of Object.entries(securityHeaders)) {
    headers.set(name, value);
  }
  if (!headers.has("cache-control")) {
    headers.set("cache-control", "no-store");
  }
  if (corsOrigin !== null) {
    headers.set("access-control-allow-origin", corsOrigin);
    headers.set("vary", "Origin");
  }
  return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
}

/**
 * İstek web kaynağındansa ve uç web'e açıksa izinli kaynak; değilse null. Paylaşılan notun şifreli bloğu
 * (`/v1/public/shares/:id`) sitenin paylaşım sayfasından okunur. Saf fonksiyondur.
 */
export function allowedCorsOrigin(origin: string | null, path: string, siteOrigin: string): string | null {
  return origin !== null && origin === siteOrigin && (webRoutes.has(path) || path.startsWith(adminPrefix) || publicSharePath.test(path)) ? origin : null;
}

/** CORS ön kontrol yanıtı; izinli değilse 403. Saf fonksiyondur. */
function preflight(request: Request, path: string, siteOrigin: string): Response {
  const origin: string | null = allowedCorsOrigin(request.headers.get("origin"), path, siteOrigin);
  if (origin === null) {
    return finalizeResponse(errorResponse(new ApiError("forbidden", "Access from this origin is not allowed.")), null);
  }
  const response: Response = new Response(null, {
    status: 204,
    headers: {
      "access-control-allow-methods": "GET, POST, PUT, DELETE",
      "access-control-allow-headers": "authorization, content-type",
      "access-control-max-age": "600",
    },
  });
  return finalizeResponse(response, origin);
}

/** Hız sınırı: aşılırsa `rate_limited`. */
async function enforceLimit(limiter: RateLimit, key: string): Promise<void> {
  const outcome: RateLimitOutcome = await limiter.limit({ key });
  if (!outcome.success) {
    throw new ApiError("rate_limited", "Too many requests; wait a moment and try again.");
  }
}

/**
 * Toplantıya bağlı isteğin işi: başarısız olursa hata kodu (`meetingFailureCode`) kullanıcının toplantısına yazılır
 * (`recordMeetingFailure`; yönetim panelinde "ne ters gitti"; yazım hatası yanıtı değiştirmez) ve hata olduğu gibi
 * fırlatılır.
 */
async function withMeetingFailures(
  db: D1Database,
  userId: string,
  meetingId: string,
  now: Date,
  work: () => Promise<Response>,
): Promise<Response> {
  try {
    return await work();
  } catch (error: unknown) {
    const code: string | null = meetingFailureCode(error);
    if (code !== null) {
      await recordMeetingFailure(db, userId, meetingId, code, now);
    }
    throw error;
  }
}

/** Toplantı kimliği başlığı (`x-meeting-id`, UUID). */
function meetingIdHeader(request: Request): string {
  const value: string | null = optionalMeetingIdHeader(request);
  if (value === null) {
    throw new ApiError("bad_request", "The x-meeting-id header (meeting session ID) is required.");
  }
  return value;
}

/** İsteğe bağlı toplantı kimliği başlığı; yoksa null, varsa UUID olmalı (değilse `bad_request`). */
function optionalMeetingIdHeader(request: Request): string | null {
  const value: string | null = request.headers.get("x-meeting-id");
  if (value === null) {
    return null;
  }
  if (!z.uuid().safeParse(value).success) {
    throw new ApiError("bad_request", "The x-meeting-id header must be a valid meeting session ID.");
  }
  return value;
}

/**
 * İsteğe bağlı `x-device-key-id` başlığı (App Attest anahtar kimliği, base64): `/v1/me` etkin deneme sayısını cihazla
 * birlikte göstersin diye. Yalnızca gösterim içindir; hak toplantı başlatırken imzalı onayla denetlenir.
 * Biçim geçersizse `bad_request`.
 */
function deviceKeyIdHeader(request: Request): string | null {
  const value: string | null = request.headers.get("x-device-key-id");
  if (value === null) {
    return null;
  }
  try {
    return base64Encode(base64Decode(value));
  } catch (error: unknown) {
    if (error instanceof Base64Error) {
      throw new ApiError("bad_request", "The x-device-key-id header must be base64.");
    }
    throw error;
  }
}

/** Oturum yanıtı gövdesi. Saf fonksiyondur. */
function sessionBody(tokens: SessionTokens): object {
  return {
    accessToken: tokens.accessToken,
    refreshToken: tokens.refreshToken,
    tokenType: "Bearer",
    expiresIn: tokens.expiresIn,
    userId: tokens.userId,
  };
}

const deviceChallengeSchema = z.strictObject({ purpose: z.enum(["attest", "assert"]) });
const deviceAttestSchema = z.strictObject({
  keyId: z.string().min(1).max(128),
  attestation: z.string().min(1).max(32_768),
  challenge: z.string().min(16).max(128),
});
/** `POST /v1/free/notes`: the grant request plus an optional App Attest assertion (action `free.notes`). */
const freeNoteBodySchema = freeNoteRequestSchema.extend({ device: deviceAssertionSchema.optional() });
/** `deviceCheckToken`: Apple DeviceCheck jetonu (base64, ~2–3 KB); deneme toplantısı için gerekir (bkz. `requireTrialDevice`). */
const meetingStartSchema = z.strictObject({
  device: deviceAssertionSchema.optional(),
  deviceCheckToken: z.base64().min(1).max(8192).optional(),
  /** İstemcinin kayıt kimliği: aynı kimlikle yinelenen başlatma aynı oturumu döndürür (bkz. `startMeeting`). */
  clientRef: z.string().regex(/^[A-Za-z0-9._-]{1,64}$/).optional(),
  /** Sonradan işlenen kayıt: açık toplantıyı kapatma (bkz. `MeetingStartRequest.deferred`). */
  deferred: z.boolean().optional(),
});
/** Checkout gövdesi: plan, isteğe bağlı katman (yoksa Personal) ve davet kodu. Kod plansız gönderilemez. */
const checkoutSchema = z
  .strictObject({
    plan: z.enum(["monthly", "yearly"]).optional(),
    tier: z.enum(["personal", "pro"]).optional(),
    referralCode: z.string().min(1).max(32).optional(),
  })
  .refine((body: { plan?: "monthly" | "yearly" | undefined; referralCode?: string | undefined }): boolean => body.referralCode === undefined || body.plan !== undefined, {
    path: ["plan"],
  });
const referralValidateSchema = z.strictObject({ code: z.string().min(1).max(32) });
/** Plan değişikliği gövdesi (`createPlanChange`): hedef katman ve plan. */
const planChangeSchema = z.strictObject({ tier: z.enum(["personal", "pro"]), plan: z.enum(["monthly", "yearly"]) });

/**
 * Checkout isteği. Plansız istek aylıktır: yalnızca aylık planı bilen eski istemciler için — uygulama 0.1.5 ve öncesi
 * gövdesiz (content-type'sız) POST, site bu sürümden önce `{}` gönderir. Yeni istemciler planı her zaman gönderir.
 * Content-type'sız istekte gövde boş olmalı (değilse `unsupported_media_type`).
 */
async function checkoutRequest(request: Request, surface: "app" | "web", params: URLSearchParams): Promise<CheckoutRequest> {
  // Landing campaign the site read from its own URL (query, not body: the body schema is strict, so a site that is
  // deployed before this server never gets a 400). Counted per campaign only.
  const campaign: DownloadCampaign | null = downloadCampaignOf(params.get("utm_source"), params.get("utm_campaign"));
  if (request.headers.get("content-type") === null) {
    if ((await readBodyBytes(request, smallBodyBytes)).byteLength > 0) {
      throw new ApiError("unsupported_media_type", "The request body must be application/json.");
    }
    return { tier: "personal", plan: "monthly", referralCode: null, surface, campaign };
  }
  const body = await readJsonBody(request, checkoutSchema, smallBodyBytes);
  return {
    tier: body.tier ?? "personal",
    plan: body.plan ?? "monthly",
    referralCode: body.referralCode ?? null,
    surface,
    campaign,
  };
}

const meetingEndPath: RegExp = /^\/v1\/meetings\/([0-9a-f-]{36})\/end$/;
const meetingReprocessPath: RegExp = /^\/v1\/meetings\/([0-9a-f-]{36})\/reprocess$/;
const meetingPausePath: RegExp = /^\/v1\/meetings\/([0-9a-f-]{36})\/(pause|resume)$/;

/** İstek bağlamı ve yapılandırmayla yönlendirme. */
async function route(request: Request, env: Env, config: Config, context: RequestContext, path: string): Promise<Response> {
  const db: D1Database = env.DB;
  const now: Date = context.platform.now();
  const method: string = request.method;
  const authed = async (): Promise<AuthedUser> => authenticate(db, config, bearerToken(request), context.platform.now());

  // Sağlık denetimi hız sınırından önce döner (izleme hiç 429 almaz) ve D1'e dokunmaz: döngüyle çağırmak yalnızca
  // Worker isteği harcar, veritabanı okuma ya da yazımı harcatamaz.
  if (path === "/v1/health" && method === "GET") {
    return jsonResponse(200, { status: "ok" });
  }
  // Hız sınırı ve IP özeti IPv6'da /64 önekine göredir (`clientIpKey`); Turnstile gerçek IP'yi alır.
  const ipKey: string = clientIpKey(context.clientIp);
  await enforceLimit(env.API_IP_LIMITER, `ip:${ipKey}`);

  // The voice provider's webhooks (in-app dialer, see `phone/calls.ts`): signed by the provider, no bearer token.
  if (path.startsWith(phoneWebhookPrefix)) {
    return routePhoneWebhook(request, db, context.platform, config, path, now);
  }

  if (path.startsWith("/v1/auth/") && method === "POST") {
    await enforceLimit(env.AUTH_IP_LIMITER, `ip:${ipKey}`);
    if (path === "/v1/auth/apple") {
      const body = await readJsonBody(request, identityTokenSchema, smallBodyBytes);
      const identity = await verifyAppleIdentityToken(db, context.platform, config, body.identityToken, body.nonce);
      const identityHash: string = await trialIdentityHash(config.secrets.trialHash, "apple", identity.subject);
      const userId: string = await findOrCreateUser(db, "apple", identity.subject, identityHash, now);
      log("info", "login", { provider: "apple", userId });
      return jsonResponse(200, sessionBody(await startSession(db, config, userId, now)));
    }
    if (path === "/v1/auth/apple/authorization-code") {
      // Giriş bundan bağımsızdır: site kodu girişten önce gönderir, hata alırsa konsola yazar ve girişi sürdürür.
      // Kod yalnızca Apple'da yenileme jetonuna çevrilir ve hesap silinince iptal için saklanır (bkz. `appleTokens.ts`).
      const body = await readJsonBody(request, appleAuthorizationCodeSchema, smallBodyBytes);
      await storeAppleAuthorizationCode(db, context.platform, config.appleSignIn, body.code, now);
      return jsonResponse(200, { stored: true });
    }
    if (path === "/v1/auth/google") {
      const body = await readJsonBody(request, identityTokenSchema, smallBodyBytes);
      const identity = await verifyGoogleIdentityToken(db, context.platform, config, body.identityToken, body.nonce);
      // Apple hesabıyla otomatik bağlama yoktur (ayrı kullanıcı).
      const identityHash: string = await trialIdentityHash(config.secrets.trialHash, "google", identity.subject);
      const userId: string = await findOrCreateUser(db, "google", identity.subject, identityHash, now);
      log("info", "login", { provider: "google", userId });
      return jsonResponse(200, sessionBody(await startSession(db, config, userId, now)));
    }
    if (path === "/v1/auth/refresh") {
      const body = await readJsonBody(request, refreshSchema, smallBodyBytes);
      return jsonResponse(200, sessionBody(await rotateRefreshToken(db, config, body.refreshToken, now)));
    }
    if (path === "/v1/auth/logout") {
      const body = await readJsonBody(request, refreshSchema, smallBodyBytes);
      await logout(db, body.refreshToken, now);
      return jsonResponse(200, { status: "logged_out" });
    }
  }

  if (path === "/v1/me" && method === "GET") {
    const user: AuthedUser = await authed();
    // Uygulamanın sürüm başlıkları hesabın son sürümü olarak yazılır (site ve eski uygulamalar göndermez).
    const versions: ClientVersions | null = optionalClientVersions(request);
    if (versions !== null) {
      await recordClientVersions(db, user.userId, versions, now);
    }
    return jsonResponse(200, await entitlements(db, config, user.userId, deviceKeyIdHeader(request), versions, now));
  }
  if (path === "/v1/me/ai-consent" && method === "PUT") {
    // The answer to the in-app AI disclosure (see `aiConsent.ts`): agree or withdraw.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    return jsonResponse(200, await recordAIConsent(db, request, user.userId, now));
  }
  if (path === "/v1/me/email" && (method === "GET" || method === "PUT" || method === "DELETE")) {
    // Opt-in lifecycle email (see `email/subscriptions.ts`): state, opt-in (sends the confirmation), switch off.
    const user: AuthedUser = await authed();
    if (method === "GET") {
      return jsonResponse(200, await readEmailSubscription(db, config.email, user.userId));
    }
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    if (method === "PUT") {
      return jsonResponse(200, await requestEmailOptIn(db, env.EMAIL, context.platform, config, request, user.userId, now));
    }
    return jsonResponse(200, await withdrawEmail(db, config.email, user.userId, now));
  }
  if (path === "/v1/email/unsubscribe" && method === "GET") {
    return unsubscribePageRedirect(config.siteOrigin, new URL(request.url));
  }
  if (path.startsWith("/v1/email/") && method === "POST") {
    // Links in our emails, through the site's click-through pages (and RFC 8058 one-click for unsubscribe): no bearer
    // token; the confirmation token or the signed subscription id is the credential.
    if (path === "/v1/email/unsubscribe") {
      await unsubscribeEmail(db, config, new URL(request.url), now);
      return jsonResponse(200, { status: "unsubscribed" });
    }
    await enforceLimit(env.AUTH_IP_LIMITER, `ip:${ipKey}`);
    if (path === "/v1/email/confirm") {
      const confirmed: { readonly userId: string } = await confirmEmail(db, request, now);
      runAfterResponse(context, sendWelcomeEmail(db, env.EMAIL, context.platform, config, confirmed.userId, now), "email_welcome_failed", { userId: confirmed.userId });
      return jsonResponse(200, { status: "confirmed" });
    }
    if (path === "/v1/email/not-me") {
      await rejectEmail(db, config, request, now);
      return jsonResponse(200, { status: "blocked" });
    }
  }
  if (path === "/v1/me" && method === "DELETE") {
    // Yanıt 200 ve gövdelidir (0.1.12 ve öncesi 204 bekler ama her 2xx'i kabul eder, gövdeye bakmaz): App Store
    // aboneliği süren hesapta kullanıcıya Apple'da iptal etmesi söylenir (bkz. `accountDeletionResult`). Zaten silinmiş
    // hesapta (tekrar) uyarı yoktur.
    const user: AuthedUser | null = await authenticateUnlessDeleted(db, config, bearerToken(request), now);
    if (user === null) {
      return jsonResponse(200, { deleted: true, appStoreSubscription: null, notice: null });
    }
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const deletion: AccountDeletion = await deleteAccount(db, env.SYNC_BUCKET, assistantStorageOf(env, config), context.platform, config, user.userId, now);
    return jsonResponse(200, deletion);
  }

  if (path === "/v1/device/challenge" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, deviceChallengeSchema, smallBodyBytes);
    const challenge: string = await createChallenge(db, user.userId, body.purpose, now);
    return jsonResponse(200, { challenge, expiresInSeconds: 300 });
  }
  if (path === "/v1/device/attest" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, deviceAttestSchema, 64 * 1024);
    const deviceId: string = await registerDevice(db, context.platform, config, user.userId, body);
    return jsonResponse(201, { deviceId });
  }

  if (path === "/v1/meetings/start" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, meetingStartSchema, smallBodyBytes);
    await requireAIConsent(db, request, user.userId);
    if (body.device === undefined && config.attest.policy === "required") {
      throw new ApiError("attestation_required", "This version requires device attestation (App Attest).");
    }
    const deviceId: string | null =
      body.device === undefined ? null : await verifyDeviceAssertion(db, context.platform, config, user.userId, "meetings.start", body.device);
    const clientIpHash: string = await hmacSha256Hex(config.secrets.trialHash, `trial-ip:${ipKey}`);
    const startRequest: MeetingStartRequest = { deviceId, clientIpHash, deviceCheckToken: body.deviceCheckToken ?? null, clientRef: body.clientRef ?? null, deferred: body.deferred ?? false };
    return jsonResponse(201, await startMeeting(db, context, config, user.userId, startRequest, now));
  }
  const endMatch: RegExpExecArray | null = meetingEndPath.exec(path);
  if (endMatch !== null && endMatch[1] !== undefined && method === "POST") {
    const user: AuthedUser = await authed();
    const meetingId: string = endMatch[1];
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> => {
      const row = await endMeeting(db, user.userId, meetingId, now);
      return jsonResponse(200, { meetingId: row.id, minutes: row.minutes, tokensUsed: row.tokens_used, audioSeconds: row.audio_seconds });
    });
  }
  const pauseMatch: RegExpExecArray | null = meetingPausePath.exec(path);
  if (pauseMatch !== null && pauseMatch[1] !== undefined && method === "POST") {
    // Duraklatma ve sürdürme (zaman sunucu saatidir; bkz. `meetingPause.ts`): duraklatılan süre süre sınırına ve aylık
    // süreye sayılmaz. Kullanıcı sık basabilir: vekil sınırı (dakikada 120).
    const user: AuthedUser = await authed();
    await enforceLimit(env.PROXY_USER_LIMITER, `user:${user.userId}`);
    const meetingId: string = pauseMatch[1];
    const pausing: boolean = pauseMatch[2] === "pause";
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> =>
      jsonResponse(200, pausing ? await pauseMeeting(db, user.userId, meetingId, now) : await resumeMeeting(db, user.userId, meetingId, now)),
    );
  }
  const reprocessMatch: RegExpExecArray | null = meetingReprocessPath.exec(path);
  if (reprocessMatch !== null && reprocessMatch[1] !== undefined && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const meetingId: string = reprocessMatch[1];
    await requireAIConsent(db, request, user.userId);
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> =>
      jsonResponse(200, await reprocessMeeting(db, context.platform, config, user.userId, meetingId, now)),
    );
  }

  if (path === "/v1/llm/messages" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.PROXY_USER_LIMITER, `user:${user.userId}`);
    await requireAIConsent(db, request, user.userId);
    const purpose: LLMPurpose = llmPurposeOf(request.headers.get("x-llm-purpose"));
    // Toplantı kimliği varsa çağrı o toplantının bütçesinden düşer; yoksa hesap çağrısıdır (deneme ya da abonelik
    // hakkı gerekir, kullanıcının günlük ve aylık sınırı geçerlidir).
    const meetingId: string | null = optionalMeetingIdHeader(request);
    // A free plan note (`x-free-note: <noteId>`, see `freePlan.ts`): the call reserves against the note grant's budget.
    const freeNoteId: string | null = freeNoteHeader(request);
    if (freeNoteId !== null) {
      if (meetingId !== null) {
        throw new ApiError("bad_request", "A call belongs to a meeting (x-meeting-id) or a free note (x-free-note), not both.");
      }
      // The note purposes only; the grant must be the user's, live, and the free plan must still apply (the kill switch).
      requireFreeNotePurpose(purpose);
      if (!isFreePlanClient(optionalClientVersions(request), config.freePlan.minBuild) || !freePlanAppliesTo(config.freePlan, user.userId)) {
        throw freePlanUnavailableError();
      }
      const grant: FreeNoteGrant = await requireUsableFreeNote(db, user.userId, freeNoteId);
      await requireFreeSpendHeadroom(db, config, now);
      await requireSpendHeadroom(db, config, now);
      const body = await readJsonBody(request, llmRequestSchema, config.llm.maxRequestBytes);
      const limits: UsageLimits = await userUsageLimits(db, config, user.userId, now);
      return proxyLLM(db, context, config, { kind: "free_note", userId: user.userId, grant, purpose, limits }, body);
    }
    if (meetingId === null) {
      const freePlanClient: boolean = isFreePlanClient(optionalClientVersions(request), config.freePlan.minBuild);
      const access: AccountLLMAccess = await requireAccountLLMAccess(db, config, user.userId, freePlanClient, now);
      if (access === "trial") {
        await requireTrialSpendHeadroom(db, config, now);
      }
      if (access === "free") {
        requireFreeAccountPurpose(purpose);
        await requireFreeSpendHeadroom(db, config, now);
      }
      await requireSpendHeadroom(db, config, now);
      const body = await readJsonBody(request, llmRequestSchema, llmBodyLimitBytes(config.llm.maxRequestBytes, purpose));
      const limits: UsageLimits = await userUsageLimits(db, config, user.userId, now);
      return proxyLLM(db, context, config, { kind: "account", userId: user.userId, access, purpose, limits }, body);
    }
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> => {
      // Kaydın işlenmesi (not, not parçası ve birleştirmesi, konuşmacı incelemesi) düzgün biten toplantıda işleme süresi
      // boyunca açıktır; canlı çağrılar yalnızca ek süre boyunca.
      const use: MeetingUse = liveLLMPurposes.includes(purpose) ? "live" : "processing";
      const meeting: MeetingRow = await requireUsableMeeting(db, config, user.userId, meetingId, use, now);
      // Deneme toplantısının harcaması deneme tavanına da sayılır: açık ya da yeniden açılmış deneme toplantısı tavan
      // dolduktan sonra yeni harcama açamaz.
      if (meeting.kind === "trial") {
        await requireTrialSpendHeadroom(db, config, now);
      }
      await requireSpendHeadroom(db, config, now);
      const body = await readJsonBody(request, llmRequestSchema, llmBodyLimitBytes(config.llm.maxRequestBytes, purpose));
      const limits: UsageLimits = await userUsageLimits(db, config, user.userId, now);
      return proxyLLM(db, context, config, { kind: "meeting", userId: user.userId, meeting, purpose, limits }, body);
    });
  }
  if (path === "/v1/free/notes" && method === "POST") {
    // A free plan note grant for one recording (`freePlan.ts`): only accounts on the free plan, from apps that know it.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, freeNoteBodySchema, smallBodyBytes);
    await requireAIConsent(db, request, user.userId);
    await requireFreePlanAccount(db, config, user.userId, isFreePlanClient(optionalClientVersions(request), config.freePlan.minBuild), now);
    if (body.device === undefined && config.attest.policy === "required") {
      throw new ApiError("attestation_required", "This version requires device attestation (App Attest).");
    }
    await requireFreeSpendHeadroom(db, config, now);
    await requireSpendHeadroom(db, config, now);
    const deviceId: string | null =
      body.device === undefined ? null : await verifyDeviceAssertion(db, context.platform, config, user.userId, "free.notes", body.device);
    const clientIpHash: string = await hmacSha256Hex(config.secrets.trialHash, `trial-ip:${ipKey}`);
    const note: FreeNoteResponse = await createFreeNote(
      db,
      context,
      config,
      user.userId,
      { clientRef: body.clientRef, meetingMinutes: body.meetingMinutes, deviceCheckToken: body.deviceCheckToken ?? null, deviceId, clientIpHash },
      now,
    );
    return jsonResponse(note.created ? 201 : 200, note);
  }
  if (path === "/v1/keyboard/token" && method === "POST") {
    // The keyboard's own token for Ask without opening the app (`keyboardAsk.ts`): the app asks with its session. The
    // token records whether the minting app knows the free plan (the keyboard sends no version headers).
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const freePlanClient: boolean = isFreePlanClient(optionalClientVersions(request), config.freePlan.minBuild);
    return jsonResponse(200, await mintKeyboardToken(db, assistantStorageOf(env, config), config, user, freePlanClient, now));
  }
  if (path === "/v1/keyboard/ask" && method === "POST") {
    // Only a keyboard token is accepted here, and a keyboard token nowhere else (its own issuer, audience and key).
    const user: KeyboardUser = await authenticateKeyboard(db, config, bearerToken(request), now);
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    return keyboardAsk(db, assistantStorageOf(env, config), env.ASSISTANT_DATA_KEY, context, config, request, user, now);
  }
  if (path === "/v1/transcribe" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.PROXY_USER_LIMITER, `user:${user.userId}`);
    const meetingId: string = meetingIdHeader(request);
    await requireAIConsent(db, request, user.userId);
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> => {
      // Ödenmiş sonuç pencere ve harcama denetimlerinden önce döner (bkz. `cachedTranscriptionResponse`).
      const repeated: Response | null = await cachedTranscriptionResponse(db, request, user.userId, meetingId, now);
      if (repeated !== null) {
        return repeated;
      }
      // Son geçiş sesi kaydın işlenmesidir: düzgün biten toplantıda işleme süresi boyunca açıktır.
      const usable: MeetingRow = await requireUsableMeeting(db, config, user.userId, meetingId, "processing", now);
      if (usable.kind === "trial") {
        await requireTrialSpendHeadroom(db, config, now);
      }
      await requireSpendHeadroom(db, config, now);
      // Duraklatılmış toplantıya ses yüklemesi duraklatmayı kapatır (duraklatılan süre ses yazıya dökülürken sayılmaz).
      const meeting: MeetingRow = await endPauseForAudio(db, usable, now);
      const params = parseTranscribeParams(new URL(request.url), request.headers.get("x-keyterms"), config.transcribe.maxKeyterms);
      return proxyTranscription(db, context, config, meeting, request, params);
    });
  }

  if (path === "/v1/live/deepgram-token" && method === "POST") {
    // Deepgram canlı metni için kısa ömürlü jeton: açık (bitmemiş) toplantı gerekir; her bağlantı ve yeniden bağlanma
    // yeni jeton ister (bkz. `deepgram.ts`). Gövde yoktur; toplantı `x-meeting-id` başlığındadır, toplantının Deepgram
    // akış sayısı isteğe bağlı `x-live-streams`'te (eski uygulamalar göndermez: 2).
    const user: AuthedUser = await authed();
    await enforceLimit(env.DEEPGRAM_USER_LIMITER, `user:${user.userId}`);
    const meetingId: string = meetingIdHeader(request);
    const streams: number = declaredLiveStreams(request.headers.get("x-live-streams"));
    await requireAIConsent(db, request, user.userId);
    return withMeetingFailures(db, user.userId, meetingId, now, async (): Promise<Response> => {
      const meeting: MeetingRow = await requireUsableMeeting(db, config, user.userId, meetingId, "live", now);
      return jsonResponse(200, await issueDeepgramGrant(db, context.platform, config, meeting, streams, now));
    });
  }

  if (path === "/v1/billing/checkout" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const surface: "app" | "web" = request.headers.get("x-app-version") === null ? "web" : "app";
    const checkout: CheckoutRequest = await checkoutRequest(request, surface, new URL(request.url).searchParams);
    const url: string = await createCheckout(db, context.platform, config, user.userId, checkout);
    // Server-side count of opened checkouts for the admin funnel (no account link; `conversion.ts`). It runs after the
    // response: an admin counter never turns an opened checkout into an error (a failure is logged as an alert).
    runAfterResponse(
      context,
      recordCheckoutCreated(db, surface, checkout.tier, checkout.plan, checkout.campaign, now),
      "checkout_count_failed",
      { userId: user.userId },
    );
    return jsonResponse(200, { url });
  }
  if (path === "/v1/referral" && method === "GET") {
    const user: AuthedUser = await authed();
    return jsonResponse(200, await referralSummary(db, config, user.userId, now));
  }
  if (path === "/v1/referral/validate" && method === "POST") {
    // Kod tahminine karşı kullanıcı başına dakikada 10 deneme (START_USER_LIMITER) ve IP sınırı.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, referralValidateSchema, smallBodyBytes);
    const accepted: AcceptedReferral = await requireReferral(db, config, user.userId, body.code, now);
    return jsonResponse(200, { code: accepted.code });
  }
  if (path === "/v1/billing/app-store/sync" && method === "POST") {
    // iPhone uygulaması App Store satın almasından (ya da geri yüklemeden) hemen sonra çağırır: webhook beklenmeden hesabın
    // App Store aboneliği RevenueCat'ten okunur; yanıt güncel hak durumudur (`GET /v1/me` ile aynı). Gövde yoktur.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const apiKey: string | null = config.appStore.revenueCatApiKey;
    if (apiKey === null) {
      log("alert", "app_store_sync_unconfigured", { userId: user.userId });
      throw new ApiError("app_store_unavailable", "App Store purchases can't be verified right now; try again later.");
    }
    // The answer's `offeredTiers` follow the asking app's build like `GET /v1/me` (`tiers.isTierOfferedTo`); bad version
    // headers are refused before anything is synced.
    const versions: ClientVersions | null = optionalClientVersions(request);
    await syncAppStoreSubscription(db, context.platform, { ...config.appStore, revenueCatApiKey: apiKey }, user.userId, null);
    return jsonResponse(200, await entitlements(db, config, user.userId, null, versions, context.platform.now()));
  }
  if (path === "/v1/billing/withdraw" && method === "POST") {
    // EU online withdrawal function (CRD Art. 11a; `withdrawSubscription`): no body.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    return jsonResponse(200, await withdrawSubscription(db, context.platform, config, user.userId));
  }
  if (path === "/v1/billing/change-plan" && method === "POST") {
    // Stripe abonesinin katman ya da plan değişikliği: Stripe'ın orantılı ücret önizlemeli onay sayfası (`createPlanChange`).
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const body = await readJsonBody(request, planChangeSchema, smallBodyBytes);
    return jsonResponse(200, { url: await createPlanChange(db, context.platform, config, user.userId, body) });
  }
  if (path === "/v1/billing/portal" && method === "POST") {
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    return jsonResponse(200, { url: await createPortal(db, context.platform, config, user.userId) });
  }

  if (path === "/v1/reports" && method === "POST") {
    await enforceLimit(env.REPORT_IP_LIMITER, `ip:${ipKey}`);
    // Jeton isteğe bağlıdır: hesapsız sürümler (geliştirici sürümü, iPhone) jetonsuz gönderir ve tür bütçesinin
    // dörtte birini kullanabilir (`createReport`); sitedeki iletişim formunda Turnstile zorunludur. Gönderilen jeton
    // geçerli olmalı (geçersiz jeton anonim rapora dönmez, 401).
    const token: string | null = optionalBearerToken(request);
    const user: AuthedUser | null = token === null ? null : await authenticate(db, config, token, now);
    const body: ReportInput = await readJsonBody(request, reportSchema, reportBodyMaxBytes);
    if (body.kind === "contact") {
      await verifyTurnstile(context.platform, config.secrets.turnstile, body.turnstileToken, context.clientIp);
    }
    await createReport(db, config, body, user === null ? null : user.userId, now);
    return jsonResponse(202, {});
  }
  if ((path === "/v1/telemetry" || path === "/v1/telemetry/features") && method === "POST") {
    // İstemci telemetrisi (yalnızca uygulama; bkz. `telemetry.ts`): kullanıcı başına dakikada 6 ve günde 200 istek.
    const user: AuthedUser = await authed();
    await enforceLimit(env.TELEMETRY_USER_LIMITER, `user:${user.userId}`);
    const appVersion: string = requiredAppVersion(request);
    if (path === "/v1/telemetry") {
      const body = await readJsonBody(request, telemetryEventsSchema, smallBodyBytes);
      await countTelemetryRequest(db, user.userId, now);
      await recordTelemetryEvents(db, body.events, appVersion, conversionPlatformOf(request.headers.get("x-os-version")), now);
      return jsonResponse(202, {});
    }
    const body = await readJsonBody(request, featureUsageSchema, smallBodyBytes);
    await countTelemetryRequest(db, user.userId, now);
    return jsonResponse(200, { counted: await recordFeatureUsage(db, user.userId, body, now) });
  }
  if (path === "/v1/funnel" && method === "POST") {
    // İlk açılış hunisi (yalnızca uygulama, jetonsuz; bkz. `funnel.ts`): IP başına dakikada 20. IP yalnızca sınırın
    // anahtarıdır, saklanmaz.
    await enforceLimit(env.FUNNEL_IP_LIMITER, `ip:${ipKey}`);
    const appVersion: string = requiredAppVersion(request);
    const body = await readJsonBody(request, funnelEventSchema, smallBodyBytes);
    await recordFunnelEvent(db, body, appVersion, now);
    return jsonResponse(202, {});
  }
  if (path === "/v1/pricing" && method === "GET") {
    // Sitenin fiyat sayfası (oturumsuz): satıştaki katmanlar ve sınırları (`tiers.offeredTiers`); Pro yalnızca
    // `PRO_TIER_POLICY` açıkken. Site sürüm başlığı göndermez (iPhone yapı kapısı yok). D1'e dokunmaz (hız sınırının arkasındadır).
    // The free plan (`freePlan.ts`) only while its policy is on: the site shows its card from this object.
    const free = freePlanPricing(config.freePlan);
    return new Response(JSON.stringify({ tiers: offeredTiers(config, null), ...(free === null ? {} : { free }) }), {
      status: 200,
      headers: { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=300" },
    });
  }
  if (path === "/v1/download/mac/version" && method === "GET") {
    // İndirme sayfasındaki sürüm numarası. `max-age=300` yalnızca tarayıcıda işe yarar: Worker yanıtı Cloudflare
    // kenarında önbelleklenmez, her önbelleksiz görüntüleme GitHub'a bir istek atar ve bir Worker isteği sayılır. D1'e
    // dokunmaz (hız sınırının arkasındadır).
    const version: string = await latestMacVersion(context.platform, config.appcastUrl);
    return new Response(JSON.stringify({ version }), {
      status: 200,
      headers: { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=300" },
    });
  }
  if (path === "/v1/download/mac" && method === "GET") {
    // Ağ başına günde bir indirme sayılır (bkz. `countDownload`): tekrar isteği tek okuma yapar, D1'e yazmaz.
    const params: URLSearchParams = new URL(request.url).searchParams;
    const origin: DownloadOrigin = {
      source: downloadSourceOf(params.get("src")),
      referrerHost: referrerHostOf(request.headers.get("referer")),
      campaign: downloadCampaignOf(params.get("utm_source"), params.get("utm_campaign")),
    };
    await countDownload(db, config.secrets.trialHash, ipKey, origin, now);
    return new Response(null, { status: 302, headers: { location: config.dmgUrl } });
  }
  // Bağlantı denetleyicileri HEAD sorar: aynı yönlendirme, indirme sayılmaz.
  if (path === "/v1/download/mac" && method === "HEAD") {
    return new Response(null, { status: 302, headers: { location: config.dmgUrl } });
  }

  const publicShare: RegExpExecArray | null = publicSharePath.exec(path);
  if (publicShare !== null && method === "GET") {
    // Paylaşılan notun şifreli bloğu (oturumsuz; bkz. `shares.ts`): IP başına dakikada 60.
    await enforceLimit(env.SHARE_IP_LIMITER, `ip:${ipKey}`);
    return readPublicShare(db, publicShare, now);
  }
  if (path === "/v1/shares" || path.startsWith("/v1/shares/")) {
    // Notu bağlantıyla paylaşma (yalnızca uygulama): kullanıcı başına dakikada 10 istek.
    const user: AuthedUser = await authed();
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    return routeShares(request, db, config, path, user.userId, now);
  }
  if (path.startsWith("/v1/sync/")) {
    // Mac ↔ iPhone eşitleme (yalnızca uygulama; bkz. `sync.ts`): kullanıcı başına dakikada 300 istek.
    const user: AuthedUser = await authed();
    await enforceLimit(env.SYNC_USER_LIMITER, `user:${user.userId}`);
    return routeSync(request, db, env.SYNC_BUCKET, config, path, user.userId, now);
  }

  if (path === "/v1/phone" || path.startsWith("/v1/phone/")) {
    // In-app dialer (iPhone; see `phone/calls.ts`): the app polls a call's state, so the proxy limit (120 a minute) applies.
    const user: AuthedUser = await authed();
    await enforceLimit(env.PROXY_USER_LIMITER, `user:${user.userId}`);
    return routePhone(request, db, context.platform, config, path, user.userId, context.clientCountry, now);
  }

  if (path.startsWith("/v1/assistant/")) {
    // Yapay zekâ asistanı erişimi (yalnızca uygulama; bkz. `assistant/api.ts`): kullanıcı başına dakikada 300 istek.
    const user: AuthedUser = await authed();
    await enforceLimit(env.ASSISTANT_USER_LIMITER, `user:${user.userId}`);
    // `ASSISTANT_POLICY` kapalıyken (üretimde AB D1'i oluşturulana kadar) bağlama yoktur ve hiçbir asistan kodu çalışmaz.
    const storage: AssistantStorage | null = assistantStorageOf(env, config);
    if (storage === null) {
      throw new ApiError("assistant_unavailable", "AI assistant access is not available yet.");
    }
    return routeAssistant(request, db, { ...storage, dataKey: env.ASSISTANT_DATA_KEY }, config, path, user.userId, now);
  }

  if (path.startsWith(adminPrefix)) {
    await requireCloudflareAccess(context.platform, config.access, request);
    return routeAdmin(request, env, config, context, path, await authed(), now);
  }

  throw new ApiError("not_found", "No such endpoint.");
}

const adminReportPath: RegExp = /^\/v1\/admin\/reports\/([0-9a-f-]{36})$/;
const adminUserPath: RegExp = /^\/v1\/admin\/users\/([0-9a-f-]{36})$/;
const adminComplimentaryPath: RegExp = /^\/v1\/admin\/users\/([0-9a-f-]{36})\/complimentary$/;
const adminBlogPostPath: RegExp = /^\/v1\/admin\/blog\/posts\/([^/]+)$/;
const adminBlogImagePath: RegExp = /^\/v1\/admin\/blog\/posts\/([^/]+)\/images\/([^/]+)$/;

/**
 * Yönetici uçları: istek Cloudflare Access'ten geçmiş (`requireCloudflareAccess`) ve kimliği doğrulanmış çağıran
 * `ADMIN_IDENTITIES` listesinde olmalı (değilse düz 403; gövdede kimlik yok, bkz. `requireAdmin`).
 */
async function routeAdmin(request: Request, env: Env, config: Config, context: RequestContext, path: string, user: AuthedUser, now: Date): Promise<Response> {
  const db: D1Database = env.DB;
  await requireAdmin(db, config, user.userId);
  const method: string = request.method;
  if (path === "/v1/admin/blog/posts" && method === "GET") {
    const blog: ActiveBlog = requireBlog(config.blog);
    const today: string = dayKey(now);
    const list: BlogPostList = await listBlogPosts(context.platform, blog, today);
    return jsonResponse(200, { today, posts: list.posts, changes: list.changes });
  }
  // Blog yazısı: `GET` okur, `PUT` yaratır ya da günceller, `DELETE ?sha=` siler (bkz. `blog.ts`). Her yazım GitHub'da
  // yazının pull request'ine bir commit olduğu için doğrulanmış yazımlar GitHub'a gitmeden önce kullanıcı başına
  // dakikada 10 ile sınırlıdır.
  const blogMatch: RegExpExecArray | null = adminBlogPostPath.exec(path);
  if (blogMatch !== null && blogMatch[1] !== undefined && (method === "GET" || method === "PUT" || method === "DELETE")) {
    const blog: ActiveBlog = requireBlog(config.blog);
    const slug: string = parseBlogSlug(blogMatch[1]);
    const today: string = dayKey(now);
    if (method === "GET") {
      return jsonResponse(200, await getBlogPost(context.platform, blog, slug, today));
    }
    if (method === "PUT") {
      const body = await readJsonBody(request, blogPostInputSchema, blogRequestMaxBytes);
      await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
      const saved: SavedBlogPost = await saveBlogPost(context.platform, blog, slug, body, today, now);
      log("info", "blog_post_saved", { slug, created: saved.created, status: saved.post.status, pullRequest: saved.change.number, autoMerge: saved.change.autoMerge, userId: user.userId });
      return jsonResponse(saved.created ? 201 : 200, { ...saved.post, autoMergeError: saved.autoMergeError });
    }
    const sha: string = parseBlogSha(new URL(request.url));
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const deleted: DeletedBlogPost = await deleteBlogPost(context.platform, blog, slug, sha, now);
    log("info", "blog_post_deleted", { slug, images: deleted.images, pullRequest: deleted.change.number, state: deleted.change.state, userId: user.userId });
    return jsonResponse(200, deleted);
  }
  // Yazının görseli: `PUT` yazının klasörüne yeni bir WebP yazar (bkz. `saveBlogImage`); yazımlar yazılarla aynı sınırda.
  const imageMatch: RegExpExecArray | null = adminBlogImagePath.exec(path);
  if (imageMatch !== null && imageMatch[1] !== undefined && imageMatch[2] !== undefined && method === "PUT") {
    const blog: ActiveBlog = requireBlog(config.blog);
    const slug: string = parseBlogSlug(imageMatch[1]);
    const name: string = parseBlogImageName(imageMatch[2]);
    const body = await readJsonBody(request, blogImageInputSchema, blogImageRequestMaxBytes);
    const image: DecodedBlogImage = decodeBlogImage(body.data);
    await enforceLimit(env.START_USER_LIMITER, `user:${user.userId}`);
    const saved: SavedBlogImage = await saveBlogImage(context.platform, blog, slug, name, image, now);
    log("info", "blog_image_saved", { slug, name, bytes: saved.bytes, width: saved.width, height: saved.height, pullRequest: saved.change.number, userId: user.userId });
    return jsonResponse(201, saved);
  }
  if (path === "/v1/admin/stats" && method === "GET") {
    return jsonResponse(200, await adminStats(db, config, now));
  }
  if (path === "/v1/admin/operations" && method === "GET") {
    return jsonResponse(200, await adminOperations(db, config, now));
  }
  if (path === "/v1/admin/telemetry" && method === "GET") {
    return jsonResponse(200, await adminTelemetry(db, now));
  }
  if (path === "/v1/admin/insights" && method === "GET") {
    return jsonResponse(200, await adminInsights(db, now));
  }
  if (path === "/v1/admin/product" && method === "GET") {
    return jsonResponse(200, await adminProduct(db, config, now));
  }
  if (path === "/v1/admin/trends" && method === "GET") {
    return jsonResponse(200, await adminTrends(db, now));
  }
  // Site istatistikleri Cloudflare'den okunur; ayarlar eksikse `503 analytics_unavailable` (panelin geri kalanı çalışır).
  if (path === "/v1/admin/site-analytics" && method === "GET") {
    return jsonResponse(200, await fetchSiteAnalytics(context.platform, requireSiteAnalytics(config.siteAnalytics), now));
  }
  if (path === "/v1/admin/users" && method === "GET") {
    return jsonResponse(200, await listAdminUsers(db, config, parseAdminUserFilter(new URL(request.url)), now));
  }
  const userMatch: RegExpExecArray | null = adminUserPath.exec(path);
  if (userMatch !== null && userMatch[1] !== undefined && method === "GET") {
    return jsonResponse(200, await adminUserDetail(db, config, userMatch[1], now));
  }
  // Ücretsiz tam erişim: `{grant: true, until?}` verir (ya da süresini değiştirir), `{grant: false}` kaldırır; yanıt
  // kullanıcının güncel ayrıntısıdır.
  const complimentaryMatch: RegExpExecArray | null = adminComplimentaryPath.exec(path);
  if (complimentaryMatch !== null && complimentaryMatch[1] !== undefined && method === "POST") {
    const body = await readJsonBody(request, complimentaryRequestSchema, smallBodyBytes);
    if (body.grant) {
      await grantComplimentaryAccess(db, complimentaryMatch[1], complimentaryUntilMs(body.until ?? null, now), user.userId, now);
    } else {
      await revokeComplimentaryAccess(db, complimentaryMatch[1], user.userId, now);
    }
    return jsonResponse(200, await adminUserDetail(db, config, complimentaryMatch[1], now));
  }
  // Bağlayıcı dizini incelemecisinin hesabı (`assistant/reviewer.ts`): `POST` hesabı açar ya da yeniden kullanır, ücretsiz
  // erişim ve asistan erişimi verir, örnek toplantıları yazar; `DELETE` asistan erişimini kapatır (bağlantılar düşer,
  // kopya silinir) ve ücretsiz erişimi bitirir. Yanıtta yalnızca kullanıcı kimliği vardır; parola sunucuya hiç gelmez.
  if (path === "/v1/admin/assistant/reviewer" && (method === "POST" || method === "DELETE")) {
    const storage: AssistantStorage | null = assistantStorageOf(env, config);
    if (storage === null) {
      throw new ApiError("assistant_unavailable", "AI assistant access is not available yet.");
    }
    if (method === "POST") {
      return jsonResponse(200, await seedReviewerAccount(db, storage.adb, storage.bucket, keyringOf(env.ASSISTANT_DATA_KEY), user.userId, now));
    }
    return jsonResponse(200, await removeReviewerAccount(db, storage.adb, storage.bucket, user.userId, now));
  }
  if (path === "/v1/admin/reports" && method === "GET") {
    return jsonResponse(200, await listReports(db, parseReportFilter(new URL(request.url))));
  }
  const reportMatch: RegExpExecArray | null = adminReportPath.exec(path);
  if (reportMatch !== null && reportMatch[1] !== undefined && method === "GET") {
    return jsonResponse(200, await getReport(db, reportMatch[1]));
  }
  if (reportMatch !== null && reportMatch[1] !== undefined && method === "POST") {
    const body = await readJsonBody(request, reportStatusUpdateSchema, smallBodyBytes);
    await setReportStatus(db, reportMatch[1], body.status);
    return new Response(null, { status: 204 });
  }
  throw new ApiError("not_found", "No such endpoint.");
}

/**
 * Stripe webhook'u: yalnızca Stripe ayarlarıyla (`parseStripeWebhookConfig`) çalışır; ilgisiz bir ayarın hatası (ör.
 * DeviceCheck ya da Deepgram anahtarı) ödeme olaylarını durdurmaz.
 */
async function stripeWebhook(request: Request, env: Env, context: RequestContext): Promise<Response> {
  let config: StripeWebhookConfig;
  try {
    config = parseStripeWebhookConfig(env);
  } catch (error: unknown) {
    if (error instanceof ConfigError) {
      log("alert", "stripe_webhook_config_invalid", { fields: error.fields.join(",") });
      return finalizeResponse(errorResponse(new ApiError("internal_error", "Server configuration is incomplete.")), null);
    }
    throw error;
  }
  try {
    const signature: string | null = request.headers.get("stripe-signature");
    if (signature === null) {
      throw new ApiError("webhook_invalid", "The Stripe-Signature header is required.");
    }
    const payload: string = new TextDecoder().decode(await readBodyBytes(request, webhookBodyBytes));
    const result: { duplicate: boolean } = await handleStripeWebhook(env.DB, context.platform, config, payload, signature);
    return finalizeResponse(jsonResponse(200, { received: true, duplicate: result.duplicate }), null);
  } catch (error: unknown) {
    // Sayaç hata yanıtından önce yazılır (`recordOpsEvents`, hatası yanıtı değiştirmez); imzasız ya da bozuk istekler sayılmaz.
    await recordOpsEvents(env.DB, failureEvents(error), context.platform.now());
    if (error instanceof ApiError) {
      return finalizeResponse(errorResponse(error), null);
    }
    log("error", "unhandled_error", { path: "/v1/billing/webhook", error: errorName(error) });
    return finalizeResponse(errorResponse(new ApiError("internal_error", "An unexpected server error occurred.")), null);
  }
}

/**
 * RevenueCat webhook'u (`handleRevenueCatWebhook`): yalnızca RevenueCat ayarlarıyla (`parseRevenueCatWebhookConfig`)
 * çalışır. Ayar ya da gizli değer eksikse `500` ve alarm logu (RevenueCat yeniden dener; olay kaybolmaz). RevenueCat
 * okunamazsa (`UpstreamError`) `502`: RevenueCat yeniden dener.
 */
async function revenueCatWebhook(request: Request, env: Env, context: RequestContext): Promise<Response> {
  let config: RevenueCatWebhookConfig;
  try {
    config = parseRevenueCatWebhookConfig(env);
  } catch (error: unknown) {
    if (error instanceof ConfigError) {
      log("alert", "revenuecat_webhook_config_invalid", { fields: error.fields.join(",") });
      return finalizeResponse(errorResponse(new ApiError("internal_error", "Server configuration is incomplete.")), null);
    }
    throw error;
  }
  try {
    const payload: string = new TextDecoder().decode(await readBodyBytes(request, revenueCatWebhookBodyBytes));
    const result: RevenueCatWebhookResult = await handleRevenueCatWebhook(env.DB, context.platform, config, request.headers.get("authorization"), payload);
    return finalizeResponse(jsonResponse(200, { received: true, outcome: result.outcome, users: result.users }), null);
  } catch (error: unknown) {
    await recordOpsEvents(env.DB, failureEvents(error), context.platform.now());
    if (error instanceof ApiError) {
      return finalizeResponse(errorResponse(error), null);
    }
    if (error instanceof UpstreamError) {
      log("error", "upstream_failed", { path: "/v1/webhooks/revenuecat", service: error.service, status: error.status });
      return finalizeResponse(errorResponse(new ApiError("upstream_unavailable", "A connected service is not responding right now; try again shortly.")), null);
    }
    log("error", "unhandled_error", { path: "/v1/webhooks/revenuecat", error: errorName(error) });
    return finalizeResponse(errorResponse(new ApiError("internal_error", "An unexpected server error occurred.")), null);
  }
}

/** Worker'ın istek işleyicisi: yapılandırma, CORS, yönlendirme, tek tip hata ve güvenlik başlıkları. */
export async function handleRequest(request: Request, env: Env, context: RequestContext): Promise<Response> {
  const url: URL = new URL(request.url);
  const path: string = url.pathname;
  if (path === "/v1/billing/webhook" && request.method === "POST") {
    return stripeWebhook(request, env, context);
  }
  if (path === "/v1/webhooks/revenuecat" && request.method === "POST") {
    return revenueCatWebhook(request, env, context);
  }
  let config: Config;
  try {
    config = parseConfig(env);
  } catch (error: unknown) {
    if (error instanceof ConfigError) {
      log("error", "config_invalid", { error: error.name, fields: error.fields.join(",") });
      return finalizeResponse(errorResponse(new ApiError("internal_error", "Server configuration is incomplete.")), null);
    }
    throw error;
  }
  if (request.method === "OPTIONS") {
    return preflight(request, path, config.siteOrigin);
  }
  const corsOrigin: string | null = allowedCorsOrigin(request.headers.get("origin"), path, config.siteOrigin);
  try {
    return finalizeResponse(await route(request, env, config, context, path), corsOrigin);
  } catch (error: unknown) {
    // Yönetim panelinin "Sorunlar" sayaçları (`failureEvents`: ürün retleri, servis hataları, 5xx; yazım hatası yanıtı
    // değiştirmez). Kimliksiz isteklerin biçim, kimlik ve hız sınırı hataları sayılmaz.
    await recordOpsEvents(env.DB, failureEvents(error), context.platform.now());
    if (error instanceof ApiError) {
      return finalizeResponse(errorResponse(error), corsOrigin);
    }
    if (error instanceof UpstreamError) {
      log("error", "upstream_failed", { path, service: error.service, status: error.status });
      return finalizeResponse(errorResponse(new ApiError("upstream_unavailable", "A connected service is not responding right now; try again shortly.")), corsOrigin);
    }
    log("error", "unhandled_error", { path, error: errorName(error) });
    return finalizeResponse(errorResponse(new ApiError("internal_error", "An unexpected server error occurred.")), corsOrigin);
  }
}
