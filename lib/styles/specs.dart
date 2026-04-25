import 'package:flutter/material.dart';
import 'style_spec.dart';

/// A · 焦糖布丁 — 当前版本,温暖治愈、韩系护肤感
const styleA = StyleSpec(
  code: 'A',
  name: '焦糖布丁',
  englishName: 'CARAMEL PUDDING',
  tagline: '温暖奶咖 · 治愈系',
  verticalTitle: 'PERSONA',
  bg1: Color(0xFFF7F0E4),
  bg2: Color(0xFFEAD7BE),
  card: Color(0xFFFBF7F0),
  accent: Color(0xFFB07A4F),
  accentHi: Color(0xFFD4A574),
  deepAccent: Color(0xFF6B4423),
  ink: Color(0xFF2B2826),
  inkSoft: Color(0xFF8B8278),
  displayFont: 'Playfair Display',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.light,
);

/// B · 莫兰迪雾霭 — 鼠尾草绿 / 烟灰 / 云杏
const styleB = StyleSpec(
  code: 'B',
  name: '莫兰迪雾霭',
  englishName: 'MISTY NUANCE',
  tagline: '静谧高级 · 小众质感',
  verticalTitle: 'NUANCE',
  bg1: Color(0xFFEAE6DC),
  bg2: Color(0xFFBDB7A8),
  card: Color(0xFFF4F1EC),
  accent: Color(0xFF7A8A7C),
  accentHi: Color(0xFF9FAE9F),
  deepAccent: Color(0xFF4D5550),
  ink: Color(0xFF3D3B36),
  inkSoft: Color(0xFF8A8680),
  displayFont: 'Cormorant Garamond',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.light,
);

/// C · 黑金曜石 — 深夜大牌柜台感,暗色模式
const styleC = StyleSpec(
  code: 'C',
  name: '黑金曜石',
  englishName: 'OBSIDIAN & GOLD',
  tagline: '深夜大牌 · 高对比奢华',
  verticalTitle: 'COUTURE',
  bg1: Color(0xFF1A1816),
  bg2: Color(0xFF2E2620),
  card: Color(0xFF252220),
  accent: Color(0xFFC9A96E),
  accentHi: Color(0xFFE8C98E),
  deepAccent: Color(0xFF8B7043),
  ink: Color(0xFFF2EDE4),
  inkSoft: Color(0xFFA89F8E),
  displayFont: 'Playfair Display',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.dark,
);

/// D · 奶油玫瑰 — 法式粉调,少女但不甜腻
const styleD = StyleSpec(
  code: 'D',
  name: '奶油玫瑰',
  englishName: 'ROSE CRÈME',
  tagline: '法式粉调 · 克制的甜',
  verticalTitle: 'AMOUR',
  bg1: Color(0xFFF9EDEB),
  bg2: Color(0xFFE8C5C0),
  card: Color(0xFFFCF4F2),
  accent: Color(0xFFB86B6B),
  accentHi: Color(0xFFD89090),
  deepAccent: Color(0xFF6B3A3A),
  ink: Color(0xFF3A2626),
  inkSoft: Color(0xFF8B6F6F),
  displayFont: 'DM Serif Display',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.light,
);

/// E · 森系茶灰 — Aesop 风,深绿 + 米白
const styleE = StyleSpec(
  code: 'E',
  name: '森系茶灰',
  englishName: 'BOTANIQUE',
  tagline: '自然疗愈 · Aesop 气质',
  verticalTitle: 'BOTANIQUE',
  bg1: Color(0xFFEAE7DC),
  bg2: Color(0xFFA8A090),
  card: Color(0xFFF1EEE5),
  accent: Color(0xFF3D4A35),
  accentHi: Color(0xFF6B7862),
  deepAccent: Color(0xFF2A3526),
  ink: Color(0xFF2A2E24),
  inkSoft: Color(0xFF6B6D62),
  displayFont: 'EB Garamond',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.light,
);

/// F · 杏光科技 — Urbanist + 鲜橘,Apple Health 风的现代护肤感
const styleF = StyleSpec(
  code: 'F',
  name: '杏光科技',
  englishName: 'APRICOT GLOW',
  tagline: '鲜橘几何 · 科技护肤感',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFEDEBE8),
  bg2: Color(0xFFD5D2CE),
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFFC822C),
  accentHi: Color(0xFFFFA83E),
  deepAccent: Color(0xFFB8571A),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Noto Sans SC',
  brightness: Brightness.light,
);

/// F2 · APRICOT GLOW — pixel-calibrated to docs/3 screens.jpeg per
/// docs/design-spec.md §7. styleF above is preserved as the exploratory v0.
const styleF2 = StyleSpec(
  code: 'F2',
  name: 'APRICOT GLOW',
  englishName: 'APRICOT GLOW',
  tagline: 'Pixel-matched to mockup',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFF1E0C5), // bg.warm (top anchor)
  bg2: Color(0xFFE5E5E0), // bg.cool (bottom anchor)
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFFC822C),
  accentHi: Color(0xFFFFA83E),
  deepAccent: Color(0xFFB8571A),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist', // English-only product; no CJK fallback needed
  brightness: Brightness.light,
  // warm radial glow. Backdrop renders 3 blobs at fixed alphas
  // (0.9 / 0.45 / 0.25); tune so only the peachy one reads.
  ambient1: Color(0xFFF5DCB0), // main visible warm glow
  ambient2: Color(0xFFF1E0C5), // = bg1, low-contrast filler
  ambient3: Color(0xFFE5E5E0), // = bg2, essentially invisible
);

/// F3 · APRICOT GLOW (neutral) — 移除 warm glow 图层,底板改为纯白→浅灰。
/// 按 2026-04-17 定的色卡纪律:white FFFFFF / gray 999999 / black 010101,
/// 橘色 (FC822C / FFA83E) 只在 accent 元素上出现,不再浸染背景。
const styleF3 = StyleSpec(
  code: 'F3',
  name: 'APRICOT GLOW · Neutral',
  englishName: 'APRICOT GLOW',
  tagline: 'Neutral base, orange on accent only',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFFFFFFF),
  bg2: Color(0xFFE5E5E0),
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFFC822C),
  accentHi: Color(0xFFFFA83E),
  deepAccent: Color(0xFFB8571A),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist',
  brightness: Brightness.light,
);

/// F4 · APRICOT GLOW (flat grey) — 底板从渐变收紧为纯平 `#BEBEBC`,
/// 采样自 docs/ui_reference/background_grey.png(2026-04-17)。
/// 背景零暖调,橘色仅在 accent 处出现。bg1 === bg2,LinearGradient 退化为 flat。
const styleF4 = StyleSpec(
  code: 'F4',
  name: 'APRICOT GLOW · Flat Grey',
  englishName: 'APRICOT GLOW',
  tagline: 'Flat neutral base',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFBEBEBC),
  bg2: Color(0xFFBEBEBC),
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFFC822C),
  accentHi: Color(0xFFFFA83E),
  deepAccent: Color(0xFFB8571A),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist',
  brightness: Brightness.light,
);

/// F5 · APRICOT GLOW (frosted light) — 磨砂玻璃 + 背后橘光源的三层结构:
///   • 底 ~2/3 是 flat 灰 `#BEBEBC`(延续 F4);
///   • 上 ~1/3 过渡到奶油米白 `#EFE9E0`(采样自 docs/ui_reference/grey_orange_gradient.png);
///   • 屏幕中上位置有个橘色光源,alpha 压低模拟"透过玻璃糊出来的暖光"。
/// 色卡依然严格白/灰/黑/橘四色,橘光源直接复用 accent。
const styleF5 = StyleSpec(
  code: 'F5',
  name: 'APRICOT GLOW · Frosted Light',
  englishName: 'APRICOT GLOW',
  tagline: 'Frosted glass with a warm light source',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFEFE9E0), // 上端奶油米白(屏幕上 1/3 过渡)
  bg2: Color(0xFFBEBEBC), // 下端 flat 灰(下 2/3 主体)
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFFC822C),
  accentHi: Color(0xFFFFA83E),
  deepAccent: Color(0xFFB8571A),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist',
  brightness: Brightness.light,
);

/// F6 · APRICOT GLOW (deep) — 同 F5 的三层 frosted glass 结构,但把整个
/// 橘色语言整体推深一档:accent 原来的 `#FC822C` 变成 accentHi,新 accent
/// 是 `#B8571A`(原 deepAccent 的值),deepAccent 再推到更深的 `#7A3B10`。
/// 结果:PillButton gradient 从 orange → deep orange-red 收尾在深色;所有
/// 用 `brand.accent` 的地方(dots / 进度条 / backdrop glow)同步变深,
/// 页面橘红感更"烤"而不是"糖"。
const styleF6 = StyleSpec(
  code: 'F6',
  name: 'APRICOT GLOW · Deep',
  englishName: 'APRICOT GLOW',
  tagline: 'Frosted glass, deeper orange language',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFEFE9E0),
  bg2: Color(0xFFBEBEBC),
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFB8571A),    // was deepAccent in F5
  accentHi: Color(0xFFFC822C),  // was accent in F5
  deepAccent: Color(0xFF7A3B10),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist',
  brightness: Brightness.light,
);

/// F7 · APRICOT GLOW · Slate Cool — 在 F6 基础上把底部 bg2 从纯中性灰
/// `#BEBEBC` 推到 `#B8BCBF` —— 轻微冷调但饱和度收回来,主调仍然是
/// 灰,只是带一丝冷。理由:apricot bloom 是暖色,底色稍冷一点 warm-
/// cool 对比就够了,饱和过头会变成"蓝灰"而不是"灰"。
const styleF7 = StyleSpec(
  code: 'F7',
  name: 'APRICOT GLOW · Slate Cool',
  englishName: 'APRICOT GLOW',
  tagline: 'Cooler grey base for warm-cool contrast',
  verticalTitle: 'GLOW',
  bg1: Color(0xFFEFE9E0),
  bg2: Color(0xFFB8BCBF), // was #BEBEBC in F6 — barely-cool grey, low saturation
  card: Color(0xFFFFFFFF),
  accent: Color(0xFFB8571A),
  accentHi: Color(0xFFFC822C),
  deepAccent: Color(0xFF7A3B10),
  ink: Color(0xFF010101),
  inkSoft: Color(0xFF999999),
  displayFont: 'Urbanist',
  bodyFont: 'Urbanist',
  brightness: Brightness.light,
);

/// G · 紫晶灵感 — 深茄紫 + 粉桃紫三色渐晕 + Archivo 大写,创意机构感
const styleG = StyleSpec(
  code: 'G',
  name: '紫晶灵感',
  englishName: 'AMETHYST SPARK',
  tagline: '深茄紫 · 创意机构质感',
  verticalTitle: 'SPARK',
  bg1: Color(0xFFF8F4ED),
  bg2: Color(0xFFE8DDE8),
  card: Color(0xFFFFFEFB),
  accent: Color(0xFF241A3D),
  accentHi: Color(0xFF3D2F5E),
  deepAccent: Color(0xFF120B21),
  ink: Color(0xFF1E1538),
  inkSoft: Color(0xFF8B7FA8),
  displayFont: 'Archivo',
  bodyFont: 'Archivo',
  brightness: Brightness.light,
  // 三色柔光渐晕:薰衣草 / 蜜桃 / 樱粉
  ambient1: Color(0xFFEADFF0),
  ambient2: Color(0xFFFDE5D0),
  ambient3: Color(0xFFFAD5DD),
);

const allStyles = <StyleSpec>[
  styleA,
  styleB,
  styleC,
  styleD,
  styleE,
  styleF,
  styleF2,
  styleF3,
  styleF4,
  styleF5,
  styleF6,
  styleF7,
  styleG,
];
