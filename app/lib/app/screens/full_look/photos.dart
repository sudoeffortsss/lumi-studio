import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/generation_item.dart';
import '../../models/generation_job.dart';
import '../../ui/smart_look_image.dart';
import '../../ui/tokens.dart';

/// Stable cache key for [CachedNetworkImage]. Strips the `?token=...`
/// query suffix from Supabase signed URLs so a re-signed URL (same
/// underlying object, fresh JWT) reuses the cached bitmap instead of
/// being treated as a new image — which would flash the placeholder
/// for a frame while re-decoding.
///
/// Why this matters: every `/api/generations` GET mints fresh signed
/// URLs for every history row. Each successful generation triggers a
/// `loadHistory()` that fans out as a global `notifyListeners()`. The
/// FullLookScreen subscribes to that store, so generating B while
/// viewing A would rebuild A's CachedNetworkImage with a *new* URL
/// string (same path, new `?token=`), invalidate its cacheKey, flash
/// cream, then re-render. Stabilising the key on the path-only prefix
/// makes those rebuilds no-ops at the image-cache layer.
///
/// `retryEpoch` is folded in so an `errorWidget`-triggered retry can
/// bump the salt and force a fresh fetch — preserving the existing
/// `_on*LoadFailed` recovery contract without re-introducing the
/// signed-URL-rotation flash.
String stableImageCacheKey(String url, int retryEpoch) {
  final q = url.indexOf('?');
  final path = q < 0 ? url : url.substring(0, q);
  return retryEpoch == 0 ? path : '$path#retry$retryEpoch';
}

/// Physical-pixel decode cap for the full-bleed photos on this screen
/// (hero AFTER, Compare BEFORE). Decodes to roughly the displayed size —
/// the device's longer screen edge — so an oversized source doesn't sit
/// in memory as a multi-tens-of-MB bitmap. The Compare BEFORE selfie is
/// the worst offender: a raw camera capture can be ~48 MP (~48 MB once
/// decoded) and it stays resident the whole time (Visibility
/// maintainState). Decoding at display size instead keeps the resident
/// footprint small, which is what lets FullLook survive the memory spike
/// from the heavy in-app Sephora browser without the OS purging GPU
/// textures — the all-frames jank on the FullLook↔Wardrobe swipe after
/// returning from it. ResizeImage never upscales, so smaller sources
/// (the ~1.5k-tall Gemini render) are left untouched. WWDC18 "Image and
/// Graphics Best Practices": decode at display size, not source size.
int fullBleedDecodeCap(BuildContext context) {
  final mq = MediaQuery.of(context);
  return (mq.size.longestSide * mq.devicePixelRatio).round();
}

/// "Before" photo — the user's actual selfie. The signed URL is
/// resolved by the screen and passed in. If it hasn't resolved yet
/// (fetch in flight, or no path on the profile), we render a neutral cream backdrop rather than the
/// old hero_selfie.jpg mock — better an empty placeholder than the
/// wrong face when the user taps Compare.
class BeforePhoto extends StatelessWidget {
  /// On-device selfie file for a live fresh-capture job. When present
  /// it's painted directly via [Image.file] — instant, never stale, no
  /// signed-URL round-trip — and [signedUrl] is ignored. This is what
  /// makes Compare show the *current* generation's selfie the moment
  /// it's tapped, even before the upload finishes. Null for historical
  /// viewing and reuse-path jobs, which fall through to [signedUrl].
  final String? localPath;

  final String? signedUrl;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint the signed URL.
  final VoidCallback? onLoadFailed;

  /// Stable-key salt: bumped by the screen on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const BeforePhoto({super.key, 
    this.localPath,
    this.signedUrl,
    this.onLoadFailed,
    this.retryEpoch = 0,
  });

  @override
  Widget build(BuildContext context) {
    final local = localPath;
    if (local != null && local.isNotEmpty) {
      return SizedBox.expand(
        child: Image(
          // Downsample the raw camera/gallery selfie to display size —
          // a full-res capture is huge and stays resident. See
          // [fullBleedDecodeCap].
          image: ResizeImage(
            FileImage(File(local)),
            height: fullBleedDecodeCap(context),
          ),
          fit: BoxFit.cover,
          alignment: const Alignment(0, -0.4),
          // File missing/unreadable (rare temp-dir cleanup mid-session)
          // → fall back to the neutral cream backdrop, same as a null
          // signed URL. Never the wrong face.
          errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFFEFE9E0)),
        ),
      );
    }
    final url = signedUrl;
    if (url == null) {
      return const SizedBox.expand(child: ColoredBox(color: Color(0xFFEFE9E0)));
    }
    return SizedBox.expand(
      child: CachedNetworkImage(
        imageUrl: url,
        cacheKey: stableImageCacheKey(url, retryEpoch),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.4),
        // Downsample the stored full-res selfie to display size — see
        // [fullBleedDecodeCap].
        memCacheHeight: fullBleedDecodeCap(context),
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => const ColoredBox(color: Color(0xFFEFE9E0)),
        errorWidget: (_, _, _) {
          // Defer past the build phase — see profile_screen `_Avatar`
          // for the canonical writeup of why this can't be synchronous.
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return const ColoredBox(color: Color(0xFFEFE9E0));
        },
      ),
    );
  }
}

class BeforeBadge extends StatelessWidget {
  const BeforeBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.xs,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: const [AppShadow.soft],
      ),
      child: Text(
        AppLocalizations.of(context)!.fullLookBeforeBadge,
        style: AppText.eyebrow().copyWith(letterSpacing: 3.0),
      ),
    );
  }
}

/// Hero photo for the Wardrobe → FullLook entry. The user's saved
/// generation lives in the `generations` storage bucket and is handed
/// in as a 1-hour signed URL via [GenerationItem.imageUrl]. Top-
/// biased crop matches [HeroPhoto]'s alignment so historical and
/// fresh viewings read visually identical.
///
/// **Loading / error fallback intentionally is NOT the V1 template
/// asset.** When the user is in historical mode they have a real
/// generation of *their own face*; flashing a model PNG between
/// frames (even for a single decode tick) reads as the app
/// rolling back to a stranger's photo. The neutral cream
/// (`#EFE9E0`) holds the surface tone of the surrounding glow
/// backdrop and is the same fallback [BeforePhoto] uses, so the
/// AFTER ↔ BEFORE pair behaves consistently — both go to cream
/// before either resolves to a real signed URL, never to a model.
class HistoricalHeroPhoto extends StatelessWidget {
  final String imageUrl;

  /// Base64 LQIP (`GenerationItem.thumbPreview`, ~32px WebP) — the SAME
  /// stand-in the Wardrobe tile paints. Shown as an always-present base
  /// layer so tapping a creation never flashes white while the full image
  /// decodes from disk (it was already downloaded for the tile); the blur
  /// just sharpens in place. Null → cream backdrop, as before.
  final String? lqip;

  /// Kept on the API for symmetry with [HeroPhoto] and so the call
  /// site doesn't have to branch the prop list, even though we no
  /// longer paint it. Useful if a future variant wants to opt back
  /// into the V1 model fallback for some reason — keep it threaded.
  // ignore: unused_element_parameter
  final String fallbackAsset;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint history-derived URLs.
  final VoidCallback? onLoadFailed;

  /// Stable-key salt: bumped by the screen on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const HistoricalHeroPhoto({super.key, 
    required this.imageUrl,
    this.lqip,
    required this.fallbackAsset,
    this.onLoadFailed,
    this.retryEpoch = 0,
  });

  static const Widget _creamFallback = ColoredBox(color: Color(0xFFEFE9E0));

  Uint8List? _decodeLqip() {
    final b64 = lqip;
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? preview = _decodeLqip();
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Base layers: cream, then the LQIP blur on top of it. Always
          // present beneath the full image, so the surface is never white
          // — on first tap (full still decoding from disk) or after a
          // memory-pressure re-decode, the blurred preview shows through
          // the transparent placeholder below instead of a flash.
          _creamFallback,
          if (preview != null)
            Image.memory(
              preview,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.75),
              gaplessPlayback: true,
            ),
          CachedNetworkImage(
            imageUrl: imageUrl,
            cacheKey: stableImageCacheKey(imageUrl, retryEpoch),
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.75),
            // Decode at display size, not source size — see [fullBleedDecodeCap].
            memCacheHeight: fullBleedDecodeCap(context),
            fadeInDuration: Duration.zero,
            // Transparent while decoding so the LQIP/cream beneath shows —
            // never the V1 model PNG ("someone else's face") and never white.
            placeholder: (_, _) => const SizedBox.expand(),
            errorWidget: (_, _, _) {
              final cb = onLoadFailed;
              if (cb != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) => cb());
              }
              return const SizedBox.expand();
            },
          ),
        ],
      ),
    );
  }
}

class HeroPhoto extends StatelessWidget {
  final GenerationJob? job;

  /// URL of the pre-rendered template image (Supabase Storage public
  /// URL post-2026-05-11; the IPA-bundled PNG path is retired). Used:
  ///   - When there's no live job (browse mode — Today's-Edit
  ///     tap-through with no generation in flight). Showing a
  ///     reference render of the look is correct here.
  ///   - When the live job has failed — better to show the canonical
  ///     model render than an error scrim.
  ///
  /// **Critically NOT used as the loading/error fallback inside the
  /// completed-job branch.** Once a generation has succeeded, the
  /// user has seen their own face with the look applied; if Flutter's
  /// PaintingBinding image cache evicts the bitmap (which happens
  /// when AFTER is obscured by a freshly-toggled BEFORE Visibility
  /// for long enough — common during back-and-forth Compare), the
  /// re-decode fires `loadingBuilder` again. Returning the model PNG
  /// there reads as "the app rolled my face back to a stranger."
  /// Cream (`#EFE9E0`) holds the surface tone for the half-frame the
  /// reload takes, then the user's signed-URL re-resolves on top.
  final String fallbackAsset;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint the live-job signed URL via the history fallback.
  final VoidCallback? onLoadFailed;

  /// Tapped from the failed-job error placeholder. Re-fires
  /// `/api/generate` against the same `templateId` + uploaded selfie
  /// path. Null when retry isn't meaningful here (e.g. the failure
  /// was an entitlement 402 — the screen has already routed to the
  /// paywall or the snackbar, and a retry CTA
  /// would mislead the user into hammering a guaranteed-fail call).
  final VoidCallback? onRetry;

  /// Stable-key salt: bumped by the screen on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const HeroPhoto({super.key, 
    this.job,
    required this.fallbackAsset,
    this.onLoadFailed,
    this.onRetry,
    this.retryEpoch = 0,
  });

  static const Widget _creamFallback = ColoredBox(color: Color(0xFFEFE9E0));

  // SmartLookImage handles both bundled IPA assets (V1 looks) and
  // remote URLs (post-2026-05-03 templates published live via the
  // pipeline) — the daily-content overlay can ship templates whose
  // image lives in Supabase storage, not the IPA.
  Widget _assetImage() => SmartLookImage(
    fallbackAsset,
    fit: BoxFit.cover,
    alignment: const Alignment(0, -0.75),
  );

  @override
  Widget build(BuildContext context) {
    // SizedBox.expand wraps every variant — AnimatedSwitcher's
    // internal loose-fit Stack would otherwise let the Image / shimmer
    // shrink to intrinsic size and letterbox the screen.
    final Widget content;
    if (job == null) {
      // No job → V1 pre-rendered template image. Same render the
      // user saw on Home / Today's Edit, so they don't lose context
      // jumping into FullLook from history or non-personalised flows.
      content = _assetImage();
    } else if (job!.isComplete && job!.signedUrl != null) {
      content = CachedNetworkImage(
        imageUrl: job!.signedUrl!,
        cacheKey: stableImageCacheKey(job!.signedUrl!, retryEpoch),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        // Decode at display size, not source size — see [fullBleedDecodeCap].
        memCacheHeight: fullBleedDecodeCap(context),
        fadeInDuration: Duration.zero,
        // Cream during the very first decode + on error. Once pinned,
        // this branch is rarely seen; when it is, it reads as
        // "loading my photo" not "showing someone else's face."
        placeholder: (_, _) => _creamFallback,
        errorWidget: (_, _, _) {
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return _creamFallback;
        },
      );
    } else if (job!.isFailed) {
      // Generation failed (Gemini error, network drop, 5xx, or 402
      // entitlement gate). Prior to 2026-05-14 this branch rendered
      // the V1 template's pre-baked model image. That MVP behaviour
      // shipped under a "user still gets a visible look" rationale,
      // but in practice it read as "the AI generated a stranger's
      // face" — the worst user-trust outcome possible after a paid
      // generation request. A sandbox test caught it cleanly:
      // user paid for a new weekly sub, hit daily_cap_hit due to the
      // counter-reset bug, and saw the template model image
      // back as if that were their generated selfie.
      //
      // New behaviour: explicit error placeholder. When the failure
      // is NOT an entitlement 402 (i.e. paywallReason is null), the
      // placeholder is tappable and re-fires the generation against
      // the same uploaded selfie path. When paywallReason IS set,
      // the screen's didChangeDependencies has already routed to
      // paywall/snackbar — surface only the message, no retry CTA.
      final l10n = AppLocalizations.of(context)!;
      final hasUpload = (job!.storagePath ?? '').isNotEmpty;
      final canRetry =
          job!.paywallReason == null && hasUpload && onRetry != null;
      content = _ShimmerPlaceholder(
        tone: _PlaceholderTone.error,
        message: l10n.fullLookGenerationFailed,
        secondaryMessage: canRetry ? l10n.fullLookGenerationFailedRetry : null,
        onTap: canRetry ? onRetry : null,
      );
    } else {
      // uploading / generating — actively in progress, the only state
      // where the shimmer earns its keep (signals work-in-flight).
      final l10n = AppLocalizations.of(context)!;
      final msg = job!.status == GenerationStatus.uploading
          ? l10n.fullLookUploadingSelfie
          : l10n.fullLookGenerating;
      content = _ShimmerPlaceholder(message: msg);
    }
    return SizedBox.expand(child: content);
  }
}

/// Soft amber shimmer while Gemini is baking. Matches the Apricot Glow
/// brand; avoids the hard edges a plain CircularProgressIndicator would
/// introduce on this otherwise photographic screen.
///
/// Three render modes:
///   - neutral (default) — spinner + single message. Used during upload
///     and Gemini generation.
///   - error — error icon + headline + optional secondary "tap to retry"
///     subhead. Replaces the prior V1 template-model fallback in
///     [HeroPhoto] when a generation fails (the model fallback was
///     shipping a stranger's face to users who'd just paid).
///
/// When [onTap] is provided, the whole placeholder becomes tappable
/// (used for the retry CTA in error mode). HitTestBehavior.opaque so
/// the tap registers even on the gradient background, not just the
/// text.
class _ShimmerPlaceholder extends StatelessWidget {
  final String message;
  final String? secondaryMessage;
  final VoidCallback? onTap;
  final _PlaceholderTone tone;
  const _ShimmerPlaceholder({
    required this.message,
    this.secondaryMessage,
    this.onTap,
    this.tone = _PlaceholderTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final isError = tone == _PlaceholderTone.error;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [brand.bg1, brand.bg2],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isError)
                SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
                  ),
                )
              else
                Icon(
                  Icons.error_outline_rounded,
                  color: brand.accent,
                  size: 44,
                ),
              const SizedBox(height: AppSpace.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppText.bodySoft().copyWith(
                  color: brand.ink,
                  fontSize: 15,
                ),
              ),
              if (secondaryMessage != null) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  secondaryMessage!,
                  textAlign: TextAlign.center,
                  style: AppText.bodySoft()
                      .copyWith(
                        color: brand.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      )
                      .vf,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (onTap == null) return body;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: body,
    );
  }
}

enum _PlaceholderTone { neutral, error }
