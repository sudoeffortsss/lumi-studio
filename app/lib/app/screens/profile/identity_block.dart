import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../l10n/app_localizations.dart';
import '../../data/archetype_repository.dart';
import '../../models/persona_result.dart';
import '../../state/entitlement_store.dart';
import '../../state/profile_store.dart';
import '../../ui/crown_icon.dart';
import '../../ui/lumi.dart';
import '../../ui/pinned_image.dart';
import '../../ui/tokens.dart';
import '../onboarding_selfie_screen.dart';

// ── Identity block ─────────────────────────────────────────────────

/// Raw avatar + name + one descriptive line, on the cream backdrop.
/// **No card wrapper** — the identity moment IS the page hero, and
/// boxing it into a SolidCard made it read as just-another-section.
/// Stacked vertically, centred:
///
///   [ Avatar 88px, no card ]
///   Hello, {name}            ← Urbanist 14, soft
///   {Archetype Title}        ← Playfair italic accentHi 32pt
///
/// Falls back gracefully when the user has no archetype yet (e.g.
/// pre-quiz): name shows, the title slot collapses, and the empty
/// state copy slots in below via `_NoPersonaYet`.
class IdentityBlock extends StatefulWidget {
  final String? displayName;
  final String? selfiePath;
  final PersonaResult? latest;
  const IdentityBlock({super.key, 
    required this.displayName,
    required this.selfiePath,
    required this.latest,
  });

  @override
  State<IdentityBlock> createState() => _IdentityBlockState();
}

class _IdentityBlockState extends State<IdentityBlock> {
  String? _signedUrl;
  String? _signedForPath;

  /// Bounded retry counter for [CachedNetworkImage] failures after a sign
  /// — guards against an infinite re-sign loop when the underlying
  /// storage object is genuinely missing (Lumi fallback wins after
  /// the cap). Reset whenever the source path changes.
  int _retryCount = 0;
  bool _signing = false;
  static const int _maxRetries = 2;

  /// Pin the avatar bitmap in `PaintingBinding.imageCache` so the
  /// Wardrobe tab's thumbnail flood can't push it out under LRU
  /// pressure. Without this, swiping Profile → Wardrobe → Profile
  /// surfaces the Lumi fallback for a beat while the avatar re-
  /// decodes — exactly the "again disappeared" symptom users see.
  /// Pinning is refreshed every time `_signedUrl` changes; detached
  /// in [dispose].
  final PinnedImage _avatarPin = PinnedImage();

  /// Long-lived signed URL TTL — 24h. The original 3600s was the
  /// silent root cause of "avatar disappeared after a while": once an
  /// hour rolled over, the URL stopped resolving and [CachedNetworkImage]
  /// fell to `errorWidget`; with no `didChangeDependencies` change to
  /// trigger a re-sign, the failure stuck. Cold launches always re-
  /// sign anyway, so 24h is comfortably inside the safe window.
  static const int _signTtlSeconds = 60 * 60 * 24;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) return;
    if (path == _signedForPath && _signedUrl != null) return;
    _signedForPath = path;
    _retryCount = 0;
    // Cold-start fast path: if ProfileStore has a signed URL from the
    // previous session that matches this exact path, seed `_signedUrl`
    // so the first build paints from the disk image cache (CachedNetwork-
    // Image's cacheKey is the URL's path segment, stable across signs)
    // instead of falling through to the mascot fallback while the fresh
    // sign is in flight. The URL itself may be expired — that's fine,
    // the cache hit short-circuits the network fetch. The fresh sign
    // below still runs to refresh the URL for this session and re-pin
    // the bitmap against the new token.
    final cached = ProfileScope.of(context).cachedAvatarUrlFor(path);
    if (cached != null && cached.isNotEmpty) {
      _signedUrl = cached;
    }
    _fetchSignedUrl(path);
  }

  @override
  void didUpdateWidget(IdentityBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The parent rebuilds us with a fresh selfiePath after the avatar
    // is changed (ProfileStore.save → ProfileScreen rebuilds). Re-sign
    // so the avatar reflects the new photo. No setState needed — a
    // build is already in flight, so the field writes feed straight
    // into it; _fetchSignedUrl's own setState lands when the URL
    // resolves.
    if (widget.selfiePath == oldWidget.selfiePath) return;
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) {
      _signedUrl = null;
      _signedForPath = null;
    } else if (path != _signedForPath) {
      _signedForPath = path;
      _retryCount = 0;
      _fetchSignedUrl(path);
    }
  }

  /// Sign the user_uploads object and store the result. Failures are
  /// silent — falls back to the Lumi mascot avatar so the card still
  /// renders. The dev sentinel `dev/skipped.jpg` will always 404 here,
  /// which is fine: dev users see the mascot on Profile.
  Future<void> _fetchSignedUrl(String path) async {
    if (_signing) return;
    _signing = true;
    try {
      // Bounded transient-retry: the sign call is a network round-trip,
      // so a blip (timeout / dropped socket / client error) shouldn't
      // immediately fall back to the mascot. 3 tries total with short
      // backoff. Storage/RLS/auth/4xx failures are NOT transient — let
      // them propagate to the catch below on the first throw.
      String? url;
      for (var attempt = 0; ; attempt++) {
        try {
          url = await Supabase.instance.client.storage
              .from('user_uploads')
              .createSignedUrl(path, _signTtlSeconds);
          break;
        } on TimeoutException catch (_) {
          if (attempt >= _maxRetries) rethrow;
        } on SocketException catch (_) {
          if (attempt >= _maxRetries) rethrow;
        } on http.ClientException catch (_) {
          if (attempt >= _maxRetries) rethrow;
        }
        await Future<void>.delayed(
          Duration(milliseconds: 300 * (attempt + 1)),
        );
      }
      // The loop only breaks on a successful (non-null) sign or rethrows
      // past the cap, so `url` is already promoted to non-null here.
      final signedUrl = url;
      if (!mounted || _signedForPath != path) return;
      setState(() => _signedUrl = signedUrl);
      // Re-pin against the freshly-signed URL. PaintingBinding's
      // imageCache keys by URL, so a re-signed token is a new entry
      // — the previous pin auto-detaches inside `pin()`.
      _avatarPin.pin(signedUrl);
      // Persist the fresh URL + path so the next cold start hydrates
      // `_signedUrl` via `cachedAvatarUrlFor` on first frame, skipping
      // the mascot-flash gap. Fire-and-forget — failure here only
      // means next cold start shows the flash once.
      if (context.mounted) {
        unawaited(
          ProfileScope.of(context).setCachedAvatarUrl(signedUrl, forPath: path),
        );
      }
    } catch (e) {
      debugPrint('Profile selfie sign failed for $path: $e');
    } finally {
      _signing = false;
    }
  }

  @override
  void dispose() {
    _avatarPin.unpin();
    super.dispose();
  }

  /// Called from `_Avatar`'s `errorWidget` when the signed URL fails to
  /// resolve (transient network blip, cached failure from a previously
  /// expired URL). Issues a fresh sign so the next paint hits a new
  /// URL — a re-signed token is what gets us past the cached-failure
  /// entry. Capped at [_maxRetries] so a missing storage object can't
  /// ping-pong forever.
  void _onAvatarLoadFailed() {
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) return;
    if (_retryCount >= _maxRetries) return;
    _retryCount++;
    _fetchSignedUrl(path);
  }

  /// Tap-to-change the Profile avatar. Reuses [OnboardingSelfieScreen]
  /// in `avatarMode` — the same in-app viewfinder (mirrored, flash
  /// off) and album option the rest of the app uses, rather than the
  /// system camera. That screen captures, face-checks, uploads and
  /// saves the new profile selfie, then pops; ProfileStore.save
  /// notifies, the parent rebuilds, and [didUpdateWidget] re-signs the
  /// new photo.
  void _changeAvatar() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const OnboardingSelfieScreen(avatarMode: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final name = (widget.displayName != null && widget.displayName!.isNotEmpty)
        ? widget.displayName!
        : l10n.homeNameFallback;
    final bundle = widget.latest != null
        ? ArchetypeScope.of(context).bundle(widget.latest!.archetypeId)
        : null;
    final archetypeTitle = bundle?.title ?? '—';

    // V1.0.1: surface subscription status + PAYG credit balance under
    // the persona block. EntitlementScope already exists higher in the
    // tree (MainShell). isPro covers both RC SDK and backend reason
    // mirrors; creditBalance is 0 by default so the balance line just
    // collapses out of the layout for users who never bought PAYG.
    final entitlement = EntitlementScope.of(context);
    final isPro = entitlement.isPro;
    final creditBalance = entitlement.creditBalance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 88,
          height: 88,
          child: Stack(
            children: [
              GestureDetector(
                onTap: _changeAvatar,
                behavior: HitTestBehavior.opaque,
                child: _Avatar(
                  signedUrl: _signedUrl,
                  onLoadFailed: _onAvatarLoadFailed,
                ),
              ),
              // Camera badge — signals the avatar is tappable to swap
              // the photo (standard "change profile picture" affordance).
              Positioned(
                right: 2,
                bottom: 2,
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: brand.accentHi,
                    shape: BoxShape.circle,
                    border: Border.all(color: brand.card, width: 2),
                  ),
                  child: const Icon(
                    Icons.camera_alt_rounded,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Text(
          l10n.profileHelloName(name),
          style: AppText.bodySoft().copyWith(
            fontSize: 14,
            color: brand.inkSoft,
            letterSpacing: 0.2,
          ),
        ),
        // Lumi Queen membership badge — only for active subscribers.
        // Sits between the "Hello, name" greeting and the credit /
        // identity stack so the membership status feels like part of
        // the user's identity card.
        if (isPro) ...[
          const SizedBox(height: AppSpace.xs),
          _LumiQueenBadge(label: l10n.profileLumiQueenBadge),
        ],
        // Credit balance — only renders when user has PAYG credits.
        // Sits directly under the Lumi Queen pill and ABOVE the
        // persona title (2026-05-17): the membership + credit
        // info stack reads as one "account status" cluster, then
        // the persona title is the visual hero below.
        if (creditBalance > 0) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            l10n.profileCreditBalance(creditBalance),
            style: AppText.label().copyWith(
              color: brand.inkSoft,
              fontSize: 13,
              letterSpacing: 0.2,
            ),
          ),
        ],
        const SizedBox(height: AppSpace.xs),
        // The "one line" identity moment — archetype title in
        // Playfair italic, with ink color so it reads as identity text
        // rather than an orange accent label.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            archetypeTitle,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: appText(
              32,
              FontWeight.w900,
              fontFamily: fontPlayfair,
              color: brand.ink,
              height: 1.05,
              letterSpacing: -0.4,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      ],
    );
  }
}

/// V1.0.1 Profile screen: small apricot-tinted pill rendered below
/// the user's greeting to surface "Lumi Queen" membership status.
/// Only mounted when EntitlementScope says isPro. Crown icon matches
/// the paywall's branding glyph; copy comes from ARB so localization
/// works (the brand wordmark "Lumi Queen" is intentionally NOT
/// translated — kept English even in es locale, same policy as
/// paywallLumiQueenLabel).
class _LumiQueenBadge extends StatelessWidget {
  final String label;
  const _LumiQueenBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: brand.accentHi.withValues(alpha: 0.12),
        border: Border.all(
          color: brand.accentHi.withValues(alpha: 0.5),
          width: 1,
        ),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CrownIcon(size: 12, color: brand.accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: AppText.labelStrong().copyWith(
              color: brand.accent,
              fontSize: 11,
              letterSpacing: 0.5,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String? signedUrl;
  final VoidCallback? onLoadFailed;
  const _Avatar({required this.signedUrl, this.onLoadFailed});

  /// Mascot shown when there's no real selfie (user skipped the
  /// onboarding capture) or a photo URL fails to load. Bare Lumi face:
  /// no stardust halo, no ring. The face is round and carries its own
  /// soft shadow, so it stands on its own without a frame.
  static const Widget _fallback = Center(
    child: Lumi(
      size: 88,
      mascotSize: 88,
      tilt: 0,
      lockGaze: true,
      blinkSpeed: 1.0,
      showHalo: false,
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Empty avatar — user skipped the onboarding selfie. Just the bare
    // mascot face: NO framing circle and NO stardust. The bordered
    // container below exists to crop a real photo; stacked around the
    // mascot's own round face (plus its stardust ring) it read as a
    // cluttered double ring.
    if (signedUrl == null) {
      return const SizedBox(width: 88, height: 88, child: _fallback);
    }

    // Real photo — framed circular avatar.
    return Container(
      width: 88,
      height: 88,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: brand.bg1,
        border: Border.all(
          color: brand.accent.withValues(alpha: 0.4),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: brand.accent.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: CachedNetworkImage(
        imageUrl: signedUrl!,
        // Cache by the URL path (token stripped), not the full signed
        // URL — the avatar's signed URL is re-minted on every profile
        // refresh, and a token-keyed cache would re-download + flash
        // each time. Same stable-key fix as the Wardrobe / Home grids.
        cacheKey: signedUrl!.split('?').first,
        useOldImageOnUrlChange: true,
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => const SizedBox.expand(),
        errorWidget: (_, _, _) {
          // Defer past the build phase — calling back into the parent's
          // setState directly inside errorWidget would schedule a
          // rebuild during build. The post-frame callback fires after
          // this paint settles.
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return _fallback;
        },
      ),
    );
  }
}
