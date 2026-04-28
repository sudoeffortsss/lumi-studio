/// Public barrel for the APRICOT GLOW UI kit.
///
/// This is the ONLY import a new screen should need for design-system
/// widgets and tokens. Importing widgets by their individual files still
/// works, but the barrel keeps the dependency surface auditable.
///
/// When a new shared widget lands in `lib/app/ui/`, export it from here.
/// When a scaffold widget is retired,
/// remove its line here in the same commit.
library;

export 'bracket_frame.dart';
export 'frosted_card.dart';
export 'frosted_icon_button.dart';
export 'frosted_mascot.dart';
export 'generation_banner.dart';
export 'glass_chip.dart';
export 'glass_nav_bar.dart';
export 'glass_panel.dart';
export 'glow_backdrop.dart';
export 'hero_card.dart';
export 'orange_arrow_button.dart';
export 'page_indicator.dart';
export 'pill_button.dart';
export 'tokens.dart';
