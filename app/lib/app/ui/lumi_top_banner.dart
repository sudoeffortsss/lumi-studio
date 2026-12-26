import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../models/generation_job.dart';
import '../screens/full_look_screen.dart';
import '../state/connectivity_notifier.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import 'tokens.dart';

/// Unified notification system for Lumi Studio.
///
/// Replaces the prior split between (a) bottom Material SnackBars
/// (showCapHitSnackBar, paywall success toast) and (b) per-screen top
/// orange capsules (`_TrialCreditBanner` inside TryOnSelfieScreen,
/// `GenerationBanner` wrapped via MaterialApp.builder). All
/// notifications now use the top apricot pill — visually consistent
/// across the app, never conflicts with bottom nav / panel
/// interactions.
///
/// Three pieces in this file:
///
///   1. [LumiCapsule] — the visual primitive. Apricot pill, icon +
///      message, optional close X, optional tap action. Tone variants
///      (primary / success / error) match the prior GenerationBanner
///      palette so existing brand tone is preserved.
///
///   2. [LumiNotifications] — imperative transient API. Push a
///      capsule for a fixed duration via `LumiNotifications.show(...)`.
///      One at a time; new replaces old. Uses OverlayEntry on the
///      root overlay so it floats above all routes (including
///      fullscreenDialog modals like PaywallScreen).
///
///   3. [GlobalAppBanner] — state-driven persistent banner host.
///      Inserted via `MaterialApp.builder`, sits above every route.
///      Priority resolver picks the most-relevant banner from:
///         (a) in-flight / failed generation
///         (b) cap-hit gate state (daily / period)
///         (c) trial countdown (≤2 remaining), shown ~3s then dismissed
///      Returns null when none of the above apply (no banner shown).
///
/// Layering:
///   - GlobalAppBanner positioned at top of MaterialApp.builder's Stack
///   - LumiNotifications uses root Overlay, floats ABOVE GlobalAppBanner
///   - So a transient notification (e.g. "Welcome to Lumi Queen")
///     temporarily covers the persistent banner without losing state

// ────────────────────────────────────────────────────────────────────
// LumiCapsule — the visual primitive
// ────────────────────────────────────────────────────────────────────

enum LumiCapsuleTone { primary, success, error }

class LumiCapsule extends StatelessWidget {
  /// Icon shown at the left of the capsule. Defaults to the brand
  /// sparkle. Pass `null` to suppress the icon entirely (rare —
  /// usually you want at least a tone-indicating glyph).
  final IconData? icon;

  /// The message body. Single line; overflowing text ellipsizes.
  final String message;

  /// Color variant. `primary` (apricot — the default) for trial /
  /// cap / generation-working states. `success` for completed
  /// transitions. `error` for failures.
  final LumiCapsuleTone tone;

  /// Optional whole-capsule tap action. When set, the capsule
  /// becomes interactive (InkWell ripple). Used by the generation
  /// banner to resume the in-flight FullLookScreen.
  final VoidCallback? onTap;

  /// Optional close X at the right. When set, a tappable icon
  /// appears that dismisses the banner (caller decides what dismiss
  /// means — typically clears state, e.g. `GenerationsStore.dismiss`).
  final VoidCallback? onDismiss;

  /// Replace the icon with a spinner (used by the generation banner
  /// during upload / generating states to signal active work).
  final bool showSpinner;

  const LumiCapsule({
    super.key,
    this.icon = Icons.auto_awesome_rounded,
    required this.message,
    this.tone = LumiCapsuleTone.primary,
    this.onTap,
    this.onDismiss,
    this.showSpinner = false,
  });

  Color get _backgroundColor {
    switch (tone) {
      case LumiCapsuleTone.primary:
        return brand.accentHi;
      case LumiCapsuleTone.success:
        return brand.accent;
      case LumiCapsuleTone.error:
        return const Color(0xFFC65858);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.sm,
      ),
      decoration: BoxDecoration(
        color: _backgroundColor,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showSpinner)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            )
          else if (icon != null)
            Icon(icon, color: Colors.white, size: 18),
          if (showSpinner || icon != null)
            const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              message,
              // No overflow:ellipsis — allow text to wrap onto multiple
              // lines if it exceeds the available width. The pill grows
              // vertically to fit. softWrap=true is the default but
              // explicit here so future edits don't reintroduce the
              // single-line-truncation bug (caught 2026-05-14: "Resets
              // tomorrow ☕" ellipsized to "T" on iPhone Pro width).
              softWrap: true,
              style: AppText.labelStrong().copyWith(
                color: Colors.white,
                fontSize: 13,
                // Explicit `decoration: TextDecoration.none` prevents
                // Flutter's "no Material ancestor" debug yellow
                // underline showing through, in case the always-
                // Material-wrap below somehow gets bypassed.
                decoration: TextDecoration.none,
              ),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: AppSpace.sm),
            GestureDetector(
              onTap: onDismiss,
              behavior: HitTestBehavior.opaque,
              child: const Icon(Icons.close, color: Colors.white, size: 16),
            ),
          ],
        ],
      ),
    );

    // Always wrap in Material so Text has a proper Material ancestor.
    // Without this, Flutter's debug build draws a yellow underline
    // through unparented Text widgets (caught 2026-05-14: visible
    // underline through "Resets tomorrow" in the cap-hit pill).
    // `color: transparent` keeps the underlying pill's decoration
    // showing through; InkWell only added when onTap is wired.
    return Material(
      color: Colors.transparent,
      child: onTap == null
          ? body
          : InkWell(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              onTap: onTap,
              child: body,
            ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// LumiNotifications — imperative transient overlay API
// ────────────────────────────────────────────────────────────────────

/// Imperative top-capsule notification system. Use for **transient**
/// status messages that fire on user action — e.g. "Welcome to Lumi
/// Queen" after paywall purchase, "Save failed. Try again." on a
/// favorite toggle failure.
///
/// **Use [GlobalAppBanner] instead** for **persistent state-driven**
/// banners (trial countdown, cap-hit, generation in flight). Those
/// observe state and reflect it as long as the state holds; they
/// don't need imperative push.
///
/// One notification at a time. Calling `show()` while another is
/// visible immediately replaces it (no queue). This matches the
/// SnackBar dedup behavior we'd hand-rolled in `cap_hit_snackbar.dart`,
/// just lifted into the same widget family as the rest of the system.
class LumiNotifications {
  // Singleton state — there's only one app, one transient notif at
  // a time. Module-private; no callers should mutate directly.
  static OverlayEntry? _entry;
  static Timer? _timer;

  /// Push a transient notification. If another is showing, the
  /// existing one is removed immediately and replaced with this one.
  /// Caller does NOT need to await dismissal — the notif auto-removes
  /// after [duration].
  ///
  /// Uses the **root** overlay (`Overlay.of(context, rootOverlay: true)`)
  /// so the notification floats above all pushed routes including
  /// fullscreenDialog modals. If you want a notification scoped to
  /// a specific route's overlay, pass `rootOverlay: false` —
  /// pragmatically that's never the right choice for app-level
  /// notifications, hence not exposed as a parameter.
  static void show(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
    IconData? icon = Icons.auto_awesome_rounded,
    LumiCapsuleTone tone = LumiCapsuleTone.primary,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      debugPrint(
        'LumiNotifications.show: no root Overlay in context; '
        'dropping notification "$message"',
      );
      return;
    }

    // Dismiss any currently-showing notif. Order matters: cancel
    // the timer first so it doesn't fire on an already-removed entry,
    // then remove the entry. The single-instance design means we
    // never have a stale (entry, timer) pair lingering.
    _timer?.cancel();
    _timer = null;
    if (_entry != null && _entry!.mounted) {
      _entry!.remove();
    }
    _entry = null;

    final entry = OverlayEntry(
      builder: (ctx) => Positioned(
        top: MediaQuery.of(ctx).padding.top + 8,
        left: 12,
        right: 12,
        child: SafeArea(
          bottom: false,
          child: Center(
            child: LumiCapsule(
              icon: icon,
              message: message,
              tone: tone,
            ),
          ),
        ),
      ),
    );

    _entry = entry;
    overlay.insert(entry);

    _timer = Timer(duration, () {
      if (_entry == entry && entry.mounted) {
        entry.remove();
      }
      if (_entry == entry) {
        _entry = null;
      }
      _timer = null;
    });
  }

  /// Immediately dismiss any active notification. Safe to call when
  /// nothing is showing. Useful if a calling context wants to clear
  /// the screen before a critical interaction (e.g. before showing a
  /// dialog).
  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    if (_entry != null && _entry!.mounted) {
      _entry!.remove();
    }
    _entry = null;
  }
}

// ────────────────────────────────────────────────────────────────────
// GlobalAppBanner — state-driven persistent banner host
// ────────────────────────────────────────────────────────────────────

/// App-wide persistent banner. Inserted via `MaterialApp.builder` so
/// it sits above every route. Resolves which banner (if any) to show
/// based on the priority order:
///
///   1. **Generation in flight / done-not-acked / failed-with-content**
///      — active work or recent result the user can return to. Tap
///      to resume to FullLookScreen.
///
///   2. **Cap hit (daily / yearly period)** — subscribed user but
///      blocked from generating. Informational; tells the user why
///      taps aren't working.
///
///   3. **Trial countdown (≤2 remaining)** — soft urgency cue for
///      users approaching trial exhaustion. Auto-dismisses after 3s
///      (see [_AutoDismissCapsule]) and re-shows briefly when the count
///      drops; not held open like Priority 1.
///
/// Returns null (no banner) when none of the above apply. The host
/// uses a `Stack` so the underlying route's content is never
/// shifted by banner presence — the banner overlays the top inset.
///
/// **Note**: Generation banner with paywall-reason failures is
/// suppressed (the paywall flow handles the user's view). Same as
/// prior `GenerationBanner` semantics.
class GlobalAppBanner extends StatelessWidget {
  final Widget child;
  final ConnectivityNotifier connectivity;

  /// The app's Navigator. This widget sits beside it and not below it, so
  /// `Navigator.of(context)` finds nothing here.
  final GlobalKey<NavigatorState> navigator;
  const GlobalAppBanner({
    super.key,
    required this.child,
    required this.connectivity,
    required this.navigator,
  });

  @override
  Widget build(BuildContext context) {
    // IMPORTANT: this build deliberately does NOT subscribe to
    // GenerationsScope / EntitlementScope / AppLocalizations. The store
    // subscription is pushed down into [_BannerSlot] so that store
    // notifies only dirty that leaf — not this Stack, and not the
    // Navigator subtree at child index 0.
    //
    // Why: GlobalAppBanner sits in MaterialApp.builder, directly above
    // the MaterialApp's Navigator. If GlobalAppBanner is dirty at the
    // same frame the Navigator is mid-transaction (e.g. a modal bottom
    // sheet's transition + keyboard animation + Hero controller all
    // active, while a background generation finishes and notifies),
    // the Stack rebuild can land Navigator.build while its own
    // `_debugLocked` is still true, tripping the assertion
    // `'!_debugLocked': is not true` in NavigatorState.build.
    //
    // Keeping this widget store-agnostic + a stable 2-child Stack means
    // notify-driven rebuilds never touch the Navigator's parent chain —
    // the race window closes.
    return Stack(
      children: [
        child,
        Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          left: 12,
          right: 12,
          child: SafeArea(
            bottom: false,
            child: Center(
              child: _BannerSlot(
                connectivity: connectivity,
                navigator: navigator,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Leaf widget that resolves and renders the current persistent banner.
///
/// All store subscriptions (GenerationsScope, EntitlementScope,
/// AppLocalizations) live here. When any of those notify, only this
/// leaf rebuilds — its sibling at the Stack's index 0 (the Navigator
/// subtree) is not touched, avoiding the Navigator transaction race
/// documented on [GlobalAppBanner.build].
///
/// Returns `SizedBox.shrink()` when no banner applies, so the Stack's
/// children count stays constant across all states.
class _BannerSlot extends StatelessWidget {
  const _BannerSlot({required this.connectivity, required this.navigator});

  final ConnectivityNotifier connectivity;
  final GlobalKey<NavigatorState> navigator;

  @override
  Widget build(BuildContext context) {
    // Rebuild this leaf (only) on connectivity changes too, so the offline
    // banner appears/clears live. Stays in the leaf to preserve the
    // Navigator-race avoidance documented on GlobalAppBanner.build.
    return ListenableBuilder(
      listenable: connectivity,
      builder: (context, _) =>
          _resolveBanner(context) ?? const SizedBox.shrink(),
    );
  }

  /// Returns the LumiCapsule to render, or null if no banner applies.
  ///
  /// Cap-hit messages (dailyCapHit / periodCapHit) are NOT in this
  /// resolver. They're transient — fired via `LumiNotifications.show`
  /// from each tap-site that blocks on cap-hit, with a ~4s auto-
  /// dismiss. Pinning them persistently was rejected on UX grounds
  /// (caught 2026-05-14): the cap-hit state lasts till UTC midnight,
  /// but a banner that lingers all day is visual noise.
  Widget? _resolveBanner(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return null;

    // Priority 0: offline. Persistent (non-auto-dismiss) so the user knows
    // writes (e.g. their quiz result) are deferred until reconnect — the
    // same feedback the delete-account flow gives. Clears automatically on
    // reconnect, when the outbox also flushes (ConnectivityNotifier).
    if (!connectivity.isOnline) {
      return LumiCapsule(
        icon: Icons.cloud_off_rounded,
        message: l10n.offlineBanner,
        tone: LumiCapsuleTone.error,
      );
    }

    // Priority 1: generation in flight / recent result.
    final generationsStore = GenerationsScope.of(context);
    final job = generationsStore.current;
    if (job != null && _shouldShowGenerationBanner(job)) {
      return _buildGenerationCapsule(context, job, l10n, generationsStore);
    }

    // Priority 2: trial countdown for the last 2 generations.
    //
    // This is a soft reminder that fires ONCE, on the DECREMENT event — the
    // moment a generation drops the user to 2 remaining, then again to 1 — and
    // self-dismisses after 3s via [_AutoDismissCapsule]. It must NEVER re-fire
    // on a cold restart at the same count. That "show only on the event, not
    // on restart" contract lives in [EntitlementStore.shouldAnnounceTrial] /
    // [markTrialAnnounced], which persist the lowest-announced count across
    // launches — the widget-State keying alone couldn't do this (State is
    // recreated every launch, which was the "shows on every restart" bug).
    //
    // Keyed by `remaining` so a same-session drop (2 -> 1) builds a fresh
    // State and re-shows the pill; `markTrialAnnounced` is called on dismiss
    // (not on show) so the 3s display isn't cut short by the gate flipping.
    //
    // History: this was `_TrialCreditBanner`, a StatelessWidget scoped to
    // TryOnSelfieScreen, so it vanished on navigation. 3ff81f5 promoted it to
    // this global host and it became always-on (272b42c made cap-hit transient
    // but left this one persistent — the "capsule never goes away" regression).
    final entitlement = EntitlementScope.of(context);
    if (entitlement.isInTrial) {
      final remaining = entitlement.trialGensRemaining;
      if (remaining != null && entitlement.shouldAnnounceTrial(remaining)) {
        return _AutoDismissCapsule(
          key: ValueKey('trial-free-tries-$remaining'),
          onDismissed: () => entitlement.markTrialAnnounced(remaining),
          child: LumiCapsule(
            icon: Icons.auto_awesome_rounded,
            message: l10n.tryOnFreeTriesLeft(remaining),
            tone: LumiCapsuleTone.primary,
          ),
        );
      }
    }

    return null;
  }

  /// Decide whether to render a generation-state capsule for this job.
  ///
  /// Suppress in these cases:
  ///   - `bannerDismissed` flag set: user (or auto-dismiss timer)
  ///     acknowledged the success/failure capsule. The job data
  ///     itself stays in `_current` (so FullLookScreen keeps its
  ///     hero) — only the banner hides.
  ///   - Refused for payment while its page is on top. That page asks the
  ///     user to pay, and a red "Generation failed" above it would read
  ///     like a real AI failure. Anywhere else nobody has told them.
  ///   - Finished while its page is on top. The look is there to see, and
  ///     the capsule would lie on the one that asks whether they like it.
  ///
  /// Everything else gets a capsule:
  ///   - uploading / generating: working state with spinner
  ///   - complete: success state with check icon + tap-to-view
  ///     (auto-dismisses after 3s via `_scheduleCompleteAutoDismiss`)
  ///   - failed (non-paywall): error state with retry-via-tap
  bool _shouldShowGenerationBanner(GenerationJob job) {
    if (job.bannerDismissed) return false;
    final isForItsPage = job.status == GenerationStatus.complete ||
        (job.status == GenerationStatus.failed && job.paywallReason != null);
    return !isForItsPage || !_isOpen(job.templateId);
  }

  Widget _buildGenerationCapsule(
    BuildContext context,
    GenerationJob job,
    AppLocalizations l10n,
    GenerationsStore store,
  ) {
    final (label, icon, tone, showSpinner) = switch (job.status) {
      GenerationStatus.uploading => (
          l10n.generationBannerUploading,
          Icons.cloud_upload_outlined,
          LumiCapsuleTone.primary,
          true,
        ),
      GenerationStatus.generating => (
          l10n.generationBannerCreating,
          Icons.brush_outlined,
          LumiCapsuleTone.primary,
          true,
        ),
      GenerationStatus.complete => (
          l10n.generationBannerReady,
          Icons.check_circle_outline,
          LumiCapsuleTone.success,
          false,
        ),
      GenerationStatus.failed => (
          l10n.generationBannerFailed,
          Icons.error_outline,
          LumiCapsuleTone.error,
          false,
        ),
    };

    return LumiCapsule(
      icon: icon,
      message: label,
      tone: tone,
      showSpinner: showSpinner,
      onTap: () => _openLook(job.templateId),
      onDismiss: job.isInFlight ? null : store.dismiss,
    );
  }

  Route<dynamic>? get _pageOnTop {
    Route<dynamic>? page;
    navigator.currentState?.popUntil((top) {
      page = top;
      return true; // only looking, nothing is popped
    });
    return page;
  }

  bool _isOpen(String look) => _pageOnTop?.settings.arguments == look;

  /// Back to the look that is being made, unless it is the page on top. A page
  /// that cannot be left is waiting for something, such as Apple. It will close
  /// or replace itself, and with another page above it, it would close that one.
  void _openLook(String look) {
    final isWaiting =
        _pageOnTop?.popDisposition == RoutePopDisposition.doNotPop;
    if (isWaiting || _isOpen(look)) return;
    navigator.currentState?.push(FullLookScreen.route(look));
  }
}

// ────────────────────────────────────────────────────────────────────
// _AutoDismissCapsule — show a banner child, then hide it after a delay
// ────────────────────────────────────────────────────────────────────

/// Renders [child] for [duration], then collapses to `SizedBox.shrink`.
///
/// Used by [_BannerSlot] for the trial-countdown pill so the reminder
/// shows briefly and gets out of the way, instead of pinning to the top
/// of every screen for as long as the trial-low state holds.
///
/// Re-show semantics are driven by the WIDGET KEY supplied at the call
/// site, not by this widget. Give it a key derived from whatever should
/// retrigger the timer (e.g. `ValueKey('...-$remaining')`):
///   - same key across rebuilds → same State preserved → stays hidden
///     after the first dismiss (no flicker on unrelated store notifies).
///   - key changes              → fresh State → timer restarts and the
///     child re-appears for [duration].
///
/// Isolation note: this lives BELOW [_BannerSlot], itself a leaf sibling
/// of the Navigator inside [GlobalAppBanner]'s Stack. The timer's
/// setState dirties only this widget's own subtree — never the Stack or
/// the Navigator's parent chain — so it cannot trip the `!_debugLocked`
/// Navigator assertion that motivated pushing store subscriptions down
/// into [_BannerSlot] (see [GlobalAppBanner.build]).
class _AutoDismissCapsule extends StatefulWidget {
  final Widget child;
  // Fixed at three seconds. It was an optional parameter that no call site
  // ever passed, which is a dead interface rather than a configuration point.
  static const Duration duration = Duration(seconds: 3);
  /// Fired once when the auto-dismiss timer collapses the capsule. Used by the
  /// trial-countdown pill to persist that this count has been announced (so it
  /// won't re-appear on restart). Called on dismiss — not on show — so the
  /// full [duration] plays out before the gate that produced it flips off.
  final VoidCallback? onDismissed;

  const _AutoDismissCapsule({
    super.key,
    required this.child,
    this.onDismissed,
  });

  @override
  State<_AutoDismissCapsule> createState() => _AutoDismissCapsuleState();
}

class _AutoDismissCapsuleState extends State<_AutoDismissCapsule> {
  Timer? _timer;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_AutoDismissCapsule.duration, () {
      if (!mounted) return;
      setState(() => _visible = false);
      widget.onDismissed?.call();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _visible ? widget.child : const SizedBox.shrink();
  }
}
