import 'product_recommendation.dart';

/// One in-flight or completed Gemini generation. Exposed by
/// GenerationsStore so any screen (FullLookScreen, a global banner,
/// Home) can render the same state. Jobs persist across screen pops
/// so the user can walk away while Gemini bakes.
enum GenerationStatus {
  uploading,   // selfie is being pushed to Supabase Storage
  generating,  // /api/generate is in flight
  complete,    // signed_url is ready to render
  failed,      // network / API / quota error — see [errorMessage]
}

class GenerationJob {
  GenerationJob({
    required this.templateId,
    this.archetypeId,
    required this.clientRequestId,
    required this.startedAt,
    this.status = GenerationStatus.uploading,
    this.localImagePath,
    this.storagePath,
    this.signedUrl,
    this.generationId,
    this.errorMessage,
    this.paywallReason,
    this.isFavorite = false,
    this.bannerDismissed = false,
    List<ProductRecommendation>? recommendations,
  }) : recommendations = recommendations ?? [];



  /// Template (== look_bundle id) the job is rendering. Stable
  /// per-job identifier — FullLookScreen compares
  /// `job.templateId == widget.look.id` to decide whether the live
  /// after-makeup image belongs to the look on screen.
  final String templateId;

  /// Optional archetype tag for analytics ("which persona did this
  /// user just try on"). Not load-bearing for prompt resolution
  /// post-2026-04-27 — the backend uses templateId directly.
  final String? archetypeId;

  /// Sent with /api/generate. The server makes one look for one id, so a
  /// second try of this job sends the same one. See GenerationsStore.retry.
  final String clientRequestId;
  final DateTime startedAt;

  GenerationStatus status;

  /// On-device path of the captured/picked selfie for the fresh-capture
  /// flow ([GenerationsStore.startGeneration]). Set at job creation —
  /// before the Supabase upload even starts — so the Compare "BEFORE"
  /// photo can render the *exact* selfie being generated instantly,
  /// without waiting on [storagePath] + a signed-URL round-trip. Null
  /// for the reuse-path flow ([startGenerationFromPath]: onboarding,
  /// retry), where the file was already uploaded and only [storagePath]
  /// is known. The file lives in a temp dir and is valid for the
  /// session; historical re-viewing uses the signed `originalImageUrl`
  /// instead.
  String? localImagePath;

  String? storagePath;   // the selfie path in user_uploads, filled after upload
  String? signedUrl;     // the after-image signed URL, filled on complete
  String? generationId;  // DB row id, filled on complete
  String? errorMessage;  // human-readable, filled on failed

  /// When the failure was a 402 from /api/generate (entitlement gate
  /// fired backend-side, e.g. because trial just exhausted on
  /// another device), this carries the typed reason string from the
  /// EntitlementReason enum (`needs_paywall`, `trial_exhausted`,
  /// `usage_cap`). Null for any other failure type. FullLookScreen
  /// uses this to push PaywallScreen instead of the generic error.
  String? paywallReason;
  bool isFavorite;       // mirrors generations.is_favorite, toggled via API

  /// True once the user (or the auto-dismiss timer) has acknowledged
  /// the success/failure capsule for this job. The banner reads this
  /// to decide whether to render. **Critically separate from
  /// `_current = null`**: the job data itself stays alive so
  /// FullLookScreen can keep rendering the hero photo from
  /// `signedUrl`. (Caught 2026-05-14: auto-dismiss timer was nulling
  /// `_current` after 3s, which made FullLook fall back to the
  /// template model image because its rendering branch reads
  /// `GenerationsScope.of(context).current`.)
  bool bannerDismissed;
  List<ProductRecommendation> recommendations; // product picks from templates.picks

  bool get isInFlight =>
      status == GenerationStatus.uploading || status == GenerationStatus.generating;
  bool get isComplete => status == GenerationStatus.complete;
  bool get isFailed => status == GenerationStatus.failed;
}
