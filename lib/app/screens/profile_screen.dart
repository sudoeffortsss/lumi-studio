import 'package:flutter/material.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/tokens.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl, AppSpace.md, AppSpace.xl, 112),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PROFILE', style: AppText.eyebrow()),
                  const SizedBox(height: 4),
                  Text('You', style: AppText.title()),
                  const SizedBox(height: AppSpace.xl),
                  Expanded(
                    child: Center(
                      child: FrostedCard(
                        padding: const EdgeInsets.all(AppSpace.xxl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.person_outline,
                                size: 56, color: brand.accent),
                            const SizedBox(height: AppSpace.md),
                            Text('Coming soon',
                                style: AppText.subtitle()),
                            const SizedBox(height: AppSpace.xs),
                            Text(
                              'Account, preferences, and saved looks land once the backend is wired in.',
                              textAlign: TextAlign.center,
                              style: AppText.bodySoft(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
