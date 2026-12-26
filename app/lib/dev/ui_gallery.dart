// APRICOT GLOW · component gallery
//
// Standalone dev entry. Not shipped.
//   flutter run -t lib/dev/ui_gallery.dart
//
// Purpose: one scrollable page that renders every design-system token
// and widget, a single place to look up "what does this system already
// contain?" before inventing new things.
//
// This whole lib/dev/ directory
// is scaffold and can be `rm -rf`'d when the intake workflow is mature.

import 'package:flutter/material.dart';

import '../app/ui/ui.dart';

void main() {
  runApp(const _GalleryApp());
}

class _GalleryApp extends StatelessWidget {
  const _GalleryApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'APRICOT GLOW · Gallery',
      debugShowCheckedModeBanner: false,
      theme: buildBrandTheme(),
      home: const _GalleryHome(),
    );
  }
}

class _GalleryHome extends StatefulWidget {
  const _GalleryHome();

  @override
  State<_GalleryHome> createState() => _GalleryHomeState();
}

class _GalleryHomeState extends State<_GalleryHome> {
  int _navIndex = 0;
  int _dotIndex = 1;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                AppSpace.xl,
                AppSpace.xl,
                AppSpace.xxxl * 2, // room for floating nav at bottom
              ),
              children: [
                const _Header(),
                const SizedBox(height: AppSpace.xxl),

                const _Section(
                  title: 'Color tokens',
                  eyebrow: 'brand.*',
                  child: _ColorSwatches(),
                ),

                const _Section(
                  title: 'Typography',
                  eyebrow: 'AppText.*',
                  child: _TypographyList(),
                ),

                const _Section(
                  title: 'Spacing scale',
                  eyebrow: 'AppSpace.*',
                  child: _SpacingScale(),
                ),

                const _Section(
                  title: 'Radius scale',
                  eyebrow: 'AppRadius.*',
                  child: _RadiusScale(),
                ),

                const _Section(
                  title: 'Buttons',
                  eyebrow: 'pill_button.dart',
                  child: _ButtonsDemo(),
                ),

                const _Section(
                  title: 'Circular arrow',
                  eyebrow: 'orange_arrow_button.dart',
                  child: _ArrowDemo(),
                ),

                const _Section(
                  title: 'Cards',
                  eyebrow: 'frosted_card.dart',
                  child: _CardsDemo(),
                ),

                const _Section(
                  title: 'Hero card',
                  eyebrow: 'hero_card.dart',
                  child: _HeroCardDemo(),
                ),

                const _Section(
                  title: 'Glass surfaces',
                  eyebrow: 'glass_panel.dart · glass_chip.dart',
                  child: _GlassDemo(),
                ),

                _Section(
                  title: 'Page dots',
                  eyebrow: 'page_indicator.dart',
                  child: _DotsDemo(
                    index: _dotIndex,
                    onTap: () => setState(
                      () => _dotIndex = (_dotIndex + 1) % 4,
                    ),
                  ),
                ),

                const _Section(
                  title: 'Mascot',
                  eyebrow: 'frosted_mascot.dart',
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FrostedMascot(size: 140),
                  ),
                ),

                const _Section(
                  title: 'Composition demo',
                  eyebrow: 'widgets together',
                  child: _CompositionDemo(),
                ),

                const SizedBox(height: AppSpace.xxxl),
                const _NotRenderable(),
              ],
            ),
          ),

          // Floating nav — show it in situ on top of the backdrop so
          // its glass treatment reads correctly.
          Positioned(
            left: 0,
            right: 0,
            bottom: AppSpace.lg,
            child: SafeArea(
              top: false,
              child: GlassNavBar(
                activeIndex: _navIndex,
                onTap: (i) => setState(() => _navIndex = i),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── sections ─────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('GALLERY', style: AppText.eyebrow()),
        const SizedBox(height: AppSpace.xs),
        Text('APRICOT GLOW', style: AppText.display()),
        const SizedBox(height: AppSpace.xs),
        Text(
          'Every token and widget in one place. '
          'Reference this before drawing a new screen.',
          style: AppText.bodySoft(),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String eyebrow;
  final Widget child;
  const _Section({
    required this.title,
    required this.eyebrow,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(eyebrow, style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.xs),
          Text(title, style: AppText.subtitle()),
          const SizedBox(height: AppSpace.md),
          child,
        ],
      ),
    );
  }
}

// ── color swatches ───────────────────────────────────────────────────

class _ColorSwatches extends StatelessWidget {
  const _ColorSwatches();

  @override
  Widget build(BuildContext context) {
    final entries = <(String, Color)>[
      ('bg1',        brand.bg1),
      ('bg2',        brand.bg2),
      ('card',       brand.card),
      ('accent',     brand.accent),
      ('accentHi',   brand.accentHi),
      ('deepAccent', brand.deepAccent),
      ('ink',        brand.ink),
      ('inkSoft',    brand.inkSoft),
    ];
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        for (final (name, color) in entries)
          _Swatch(name: name, color: color),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  final String name;
  final Color color;
  const _Swatch({required this.name, required this.color});

  @override
  Widget build(BuildContext context) {
    String to2(double c) =>
        (c * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    final hex = '#${to2(color.r)}${to2(color.g)}${to2(color.b)}'.toUpperCase();
    return Container(
      width: 110,
      padding: const EdgeInsets.all(AppSpace.sm),
      decoration: BoxDecoration(
        color: brand.card,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        boxShadow: const [AppShadow.soft],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 56,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color: brand.inkSoft.withValues(alpha: 0.2),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(name, style: AppText.labelStrong()),
          Text(hex, style: AppText.label()),
        ],
      ),
    );
  }
}

// ── typography ───────────────────────────────────────────────────────

class _TypographyList extends StatelessWidget {
  const _TypographyList();

  @override
  Widget build(BuildContext context) {
    final rows = <(String, TextStyle)>[
      ('display()',     AppText.display()),
      ('title()',       AppText.title()),
      ('subtitle()',    AppText.subtitle()),
      ('body()',        AppText.body()),
      ('bodySoft()',    AppText.bodySoft()),
      ('labelStrong()', AppText.labelStrong()),
      ('label()',       AppText.label()),
      ('eyebrow()',     AppText.eyebrow()),
    ];
    return SolidCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: AppSpace.sm),
              Divider(color: brand.inkSoft.withValues(alpha: 0.15), height: 1),
              const SizedBox(height: AppSpace.sm),
            ],
            Text(rows[i].$1, style: AppText.label()),
            const SizedBox(height: AppSpace.xxs),
            Text('The quick brown fox', style: rows[i].$2),
          ],
        ],
      ),
    );
  }
}

// ── spacing ──────────────────────────────────────────────────────────

class _SpacingScale extends StatelessWidget {
  const _SpacingScale();

  @override
  Widget build(BuildContext context) {
    final steps = <(String, double)>[
      ('xxs',  AppSpace.xxs),
      ('xs',   AppSpace.xs),
      ('sm',   AppSpace.sm),
      ('md',   AppSpace.md),
      ('lg',   AppSpace.lg),
      ('xl',   AppSpace.xl),
      ('xxl',  AppSpace.xxl),
      ('xxxl', AppSpace.xxxl),
    ];
    return SolidCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (name, value) in steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    child: Text(name, style: AppText.labelStrong()),
                  ),
                  SizedBox(
                    width: 36,
                    child: Text(
                      value.toInt().toString(),
                      style: AppText.label(),
                      textAlign: TextAlign.right,
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Container(
                    height: 10,
                    width: value,
                    decoration: BoxDecoration(
                      color: brand.accent,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── radii ────────────────────────────────────────────────────────────

class _RadiusScale extends StatelessWidget {
  const _RadiusScale();

  @override
  Widget build(BuildContext context) {
    final steps = <(String, double)>[
      ('sm',   AppRadius.sm),
      ('md',   AppRadius.md),
      ('lg',   AppRadius.lg),
      ('pill', AppRadius.pill),
    ];
    return Wrap(
      spacing: AppSpace.md,
      runSpacing: AppSpace.md,
      children: [
        for (final (name, value) in steps)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: brand.card,
                  borderRadius: BorderRadius.circular(value),
                  boxShadow: const [AppShadow.soft],
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(name, style: AppText.labelStrong()),
              Text(
                value >= 999 ? '∞' : value.toInt().toString(),
                style: AppText.label(),
              ),
            ],
          ),
      ],
    );
  }
}

// ── buttons ──────────────────────────────────────────────────────────

class _ButtonsDemo extends StatelessWidget {
  const _ButtonsDemo();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PillButton(label: 'PillButton · primary', onPressed: () {}),
        const SizedBox(height: AppSpace.sm),
        PillButton(
          label: 'With trailing icon',
          onPressed: () {},
          trailingIcon: Icons.arrow_forward_rounded,
        ),
        const SizedBox(height: AppSpace.sm),
        const PillButton(label: 'Disabled', onPressed: null),
        const SizedBox(height: AppSpace.sm),
        GhostButton(label: 'GhostButton · secondary', onPressed: () {}),
      ],
    );
  }
}

class _ArrowDemo extends StatelessWidget {
  const _ArrowDemo();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        OrangeArrowButton(enabled: true, onTap: () {}),
        const SizedBox(width: AppSpace.md),
        OrangeArrowButton(enabled: false, onTap: () {}),
        const SizedBox(width: AppSpace.md),
        OrangeArrowButton(enabled: true, onTap: () {}, size: 48),
        const SizedBox(width: AppSpace.md),
        OrangeArrowButton(
          enabled: true,
          onTap: () {},
          size: 48,
          icon: Icons.check_rounded,
        ),
      ],
    );
  }
}

// ── cards ────────────────────────────────────────────────────────────

class _CardsDemo extends StatelessWidget {
  const _CardsDemo();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        FrostedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('FrostedCard', style: AppText.subtitle()),
              const SizedBox(height: AppSpace.xs),
              Text(
                'BackdropFilter blur + white @ 0.35. Reads the backdrop '
                'underneath — do not nest.',
                style: AppText.bodySoft(),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        SolidCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SolidCard', style: AppText.subtitle()),
              const SizedBox(height: AppSpace.xs),
              Text(
                'Opaque brand.card + AppShadow.soft. Use when you need '
                'guaranteed contrast (long text, forms).',
                style: AppText.bodySoft(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── hero card ───────────────────────────────────────────────────────

class _HeroCardDemo extends StatelessWidget {
  const _HeroCardDemo();

  @override
  Widget build(BuildContext context) {
    return HeroCard(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("TODAY'S EDIT", style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.sm),
          Text('A whisper of light', style: AppText.title()),
          const SizedBox(height: AppSpace.xs),
          Text(
            'TL→BR cream→apricot fill + warm-bloom shadow + thin '
            'white porcelain edge. The hero of any cream-bg screen.',
            style: AppText.bodySoft(),
          ),
        ],
      ),
    );
  }
}

// ── glass surfaces ──────────────────────────────────────────────────

class _GlassDemo extends StatelessWidget {
  const _GlassDemo();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('GlassPanel', style: AppText.subtitle()),
              const SizedBox(height: AppSpace.xs),
              Text(
                'Recessed glass — backdrop blur 24 + four edge-aligned '
                'tint gradients (TL/Top dark, BR/Bottom light) + tapered '
                'white rim with TR + BL gaps. Centre stays untinted.',
                style: AppText.bodySoft(),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Row(
          children: [
            GlassChip(
              icon: Icons.bookmark_border_rounded,
              onTap: () {},
            ),
            const SizedBox(width: AppSpace.md),
            GlassChip(
              icon: Icons.ios_share_rounded,
              size: 48,
              iconSize: 22,
              onTap: () {},
            ),
            const SizedBox(width: AppSpace.md),
            GlassChip(
              icon: Icons.compare_rounded,
              size: 36,
              iconSize: 18,
              onTap: () {},
            ),
            const SizedBox(width: AppSpace.md),
            GlassChip(
              icon: Icons.favorite_border_rounded,
              size: 36,
              iconSize: 18,
              enabled: false,
              onTap: () {},
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          'GlassChip — circular sibling, default 64pt then 48 / 36 / 36-disabled.',
          style: AppText.label(),
        ),
      ],
    );
  }
}

// ── dots ─────────────────────────────────────────────────────────────

class _DotsDemo extends StatelessWidget {
  final int index;
  final VoidCallback onTap;
  const _DotsDemo({required this.index, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SolidCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageDots(count: 4, index: index),
            const SizedBox(height: AppSpace.sm),
            Text('Tap to advance', style: AppText.label()),
          ],
        ),
      ),
    );
  }
}

// ── composition ──────────────────────────────────────────────────────

class _CompositionDemo extends StatelessWidget {
  const _CompositionDemo();

  @override
  Widget build(BuildContext context) {
    // A vertical slice that mirrors a typical screen: eyebrow + title +
    // frosted card + CTA. Shows how the pieces play together.
    return FrostedCard(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('CHAPTER 02', style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.xs),
          Text('A glimpse of you', style: AppText.title()),
          const SizedBox(height: AppSpace.sm),
          Text(
            'Six questions. Two minutes. One reading of how your '
            'presence reads to the world.',
            style: AppText.bodySoft(),
          ),
          const SizedBox(height: AppSpace.xl),
          PillButton(
            label: 'Begin',
            onPressed: () {},
            trailingIcon: Icons.arrow_forward_rounded,
          ),
          const SizedBox(height: AppSpace.sm),
          Align(
            alignment: Alignment.center,
            child: GhostButton(label: 'Maybe later', onPressed: () {}),
          ),
        ],
      ),
    );
  }
}

// ── not renderable here ──────────────────────────────────────────────

class _NotRenderable extends StatelessWidget {
  const _NotRenderable();

  @override
  Widget build(BuildContext context) {
    return SolidCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('NOT IN THIS GALLERY', style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.xs),
          Text('GenerationBanner', style: AppText.labelStrong()),
          const SizedBox(height: AppSpace.xxs),
          Text(
            'Installed once in MaterialApp.builder; reads from '
            'GenerationsScope at runtime. Not renderable standalone — '
            'see lib/app/ui/generation_banner.dart and state/'
            'generations_store.dart.',
            style: AppText.bodySoft(),
          ),
        ],
      ),
    );
  }
}
