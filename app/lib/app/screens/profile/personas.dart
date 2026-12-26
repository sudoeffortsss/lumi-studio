import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../data/archetype_repository.dart';
import '../../data/look_bundle_repository.dart';
import '../../models/archetype_bundle.dart';
import '../../models/look_bundle.dart';
import '../../ui/frosted_card.dart';
import '../../ui/page_indicator.dart';
import '../../ui/smart_look_image.dart';
import '../../ui/tokens.dart';
import '../try_on_selfie_screen.dart';

// ── Personas Explorer ─────────────────────────────────────────────

/// Horizontal-scrolling strip of all 8 PSR archetypes. Lives below
/// About You on the Profile tab. The user's own archetype is hoisted
/// to position 0; the remaining 7 are discovery surface. Each card
/// uses the archetype's primary look as a thumbnail, then opens a
/// bottom-sheet with archetype copy + signature looks.
class PersonasExplorer extends StatelessWidget {
  final String yourArchetypeId;
  const PersonasExplorer({super.key, required this.yourArchetypeId});

  @override
  Widget build(BuildContext context) {
    final repo = ArchetypeScope.of(context);
    final all = repo.all;
    if (all.isEmpty) return const SizedBox.shrink();

    final list = all.toList();
    final yours = list.where((b) => b.id == yourArchetypeId).toList();
    final others = list.where((b) => b.id != yourArchetypeId).toList();
    final ordered = [...yours, ...others];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.xl,
            AppSpace.sm,
          ),
          child: Text(
            AppLocalizations.of(context)!.profileBeautyPersonasEyebrow,
            style: AppText.eyebrow(),
          ),
        ),
        SizedBox(
          height: 232,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
            itemCount: ordered.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _PersonaCard(
              bundle: ordered[i],
              isYou: ordered[i].id == yourArchetypeId,
            ),
          ),
        ),
      ],
    );
  }
}

class _PersonaCard extends StatelessWidget {
  final ArchetypeBundle bundle;
  final bool isYou;
  const _PersonaCard({required this.bundle, required this.isYou});

  @override
  Widget build(BuildContext context) {
    final look = LookBundleScope.of(context).primaryBundleFor(bundle.id);

    return GestureDetector(
      onTap: () => _openDetail(context),
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 176,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.86),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.7),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: brand.ink.withValues(alpha: 0.08),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (look != null)
                SmartLookImage(
                  look.imageAsset,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                )
              else
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [brand.accentHi, brand.accent],
                    ),
                  ),
                ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.58, 1],
                        colors: [Color(0x00000000), Color(0x55000000)],
                      ),
                    ),
                  ),
                ),
              ),
              if (isYou)
                Positioned(
                  top: AppSpace.sm,
                  right: AppSpace.sm,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [brand.accentHi, brand.accent],
                      ),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      boxShadow: [
                        BoxShadow(
                          color: brand.accent.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.sm,
                        vertical: AppSpace.xxs,
                      ),
                      child: Text(
                        AppLocalizations.of(context)!.profileYouBadge,
                        style: AppText.eyebrow().copyWith(
                          color: Colors.white,
                          fontSize: 9,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 68,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.38),
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.42),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.md,
                          AppSpace.xs,
                          AppSpace.md,
                          AppSpace.xs,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              bundle.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appText(
                                17,
                                FontWeight.w900,
                                fontFamily: fontPlayfair,
                                color: brand.ink,
                                height: 1.05,
                                letterSpacing: -0.3,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                            const SizedBox(height: AppSpace.xxs),
                            Text(
                              bundle.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.label().copyWith(
                                color: brand.ink.withValues(alpha: 0.72),
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _PersonaDetailSheet(bundle: bundle, isYou: isYou),
    );
  }
}

class _PersonaDetailSheet extends StatelessWidget {
  final ArchetypeBundle bundle;
  final bool isYou;
  const _PersonaDetailSheet({required this.bundle, required this.isYou});

  @override
  Widget build(BuildContext context) {
    final lookRepo = LookBundleScope.of(context);
    final looks = lookRepo.bundlesForArchetype(bundle.id);
    return DraggableScrollableSheet(
      initialChildSize: 0.92,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (sheetCtx, controller) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: SolidCard(
            padding: EdgeInsets.zero,
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.all(AppSpace.xl),
              children: [
                if (isYou)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.xs),
                    child: Text(
                      AppLocalizations.of(context)!.profileYouAreEyebrow,
                      style: AppText.eyebrow().copyWith(
                        color: brand.accentHi,
                        fontSize: 10,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                Text(
                  bundle.title,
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
                const SizedBox(height: AppSpace.xs),
                Text(
                  bundle.subtitle,
                  style: AppText.bodySoft().copyWith(
                    fontSize: 14,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  bundle.aboutYou,
                  style: appText(
                    14,
                    FontWeight.w400,
                    fontFamily: fontLora,
                    color: brand.ink,
                    height: 1.55,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                if (looks.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.xl),
                  Text(
                    AppLocalizations.of(
                      context,
                    )!.profileSignatureLooks(looks.length),
                    style: AppText.eyebrow().copyWith(color: brand.accentHi),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  _PersonaLookCarousel(looks: looks),
                ],
                const SizedBox(height: AppSpace.lg),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    child: Text(
                      AppLocalizations.of(context)!.commonClose,
                      style: AppText.labelStrong().copyWith(
                        color: brand.inkSoft,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonaLookCarousel extends StatefulWidget {
  final List<LookBundle> looks;
  const _PersonaLookCarousel({required this.looks});

  @override
  State<_PersonaLookCarousel> createState() => _PersonaLookCarouselState();
}

class _PersonaLookCarouselState extends State<_PersonaLookCarousel> {
  late final PageController _controller;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 0.78,
          child: PageView.builder(
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            itemCount: widget.looks.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) =>
                _PersonaLookTile(look: widget.looks[i]),
          ),
        ),
        if (widget.looks.length > 1) ...[
          const SizedBox(height: AppSpace.sm),
          PageDots(count: widget.looks.length, index: _index),
        ],
      ],
    );
  }
}

class _PersonaLookTile extends StatelessWidget {
  final LookBundle look;
  const _PersonaLookTile({required this.look});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // Do NOT pop the persona bottom-sheet before calling open().
        //
        // Previous version (2026-05-04 → 2026-05-17): popped first,
        // then called TryOnSelfieScreen.open(context, ...). The pop
        // detached the sheet's BuildContext → inside open() the
        // `if (!context.mounted) return;` guard tripped AFTER the
        // 800ms entitlement.refresh() await → cap-hit handling,
        // paywall routing, and CreditPackFloatingWindow never fired
        // from this tap surface. Other tap surfaces (Home, Gallery)
        // worked because they didn't pop anything before calling
        // open(). Caught 2026-05-17: hit cap, tapped persona
        // template, nothing happened.
        //
        // Fix: just don't pop the sheet. open() does its own routing
        // (TryOn push / PaywallScreen / CreditPackFloatingWindow).
        // The sheet stays visible underneath; for full-screen routes
        // (TryOn, Paywall) the new screen covers it cleanly; for the
        // dialog (floating window), the dialog scrim dims it which
        // reads as "the sheet is paused behind this question." When
        // the user dismisses the dialog or backs out of TryOn, the
        // sheet is still there. User closes it manually with the
        // sheet's own drag handle / outside-tap.
        TryOnSelfieScreen.open(context, templateId: look.id);
      },
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: AspectRatio(
          aspectRatio: 0.78,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SmartLookImage(
                look.imageAsset,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.55),
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.55, 1.0],
                        colors: [Color(0x00000000), Color(0x88000000)],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: AppSpace.sm,
                right: AppSpace.sm,
                bottom: AppSpace.sm,
                child: Text(
                  look.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appText(
                    16,
                    FontWeight.w900,
                    fontFamily: fontPlayfair,
                    color: Colors.white,
                    letterSpacing: -0.2,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
