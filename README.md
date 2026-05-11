# beauty_persona

PSR（Presence / Softness / Refinement）人格美妆测试 app。
用户答 6 道题 → 映射到 8 个 archetype → 拍/选自拍 → Gemini 生成化妆后图 → 展示 4 件 Sephora 推荐产品。

**技术栈：** Flutter 3（Dart ^3.11.4）+ FastAPI（Python 3.11）+ Supabase（Postgres + Storage + Auth） + Gemini 2.5 Flash Image + Sephora RapidAPI。后端 Docker 化部署到 GCP Cloud Run。

---

## 一、整体架构

```text
┌─────────────────────────────────────────────────────────┐
│  Flutter app (lib/)                                     │
│  • PSR quiz + 八分体 scoring (纯本地)                     │
│  • ArchetypeRepository: 本地 seed asset + 远程 overlay     │
│  • ResultsStore: 内存 + 后端同步                          │
│  • GenerationsStore: 跨屏持久 in-flight 任务               │
│  • Supabase 匿名登录 + JWT 注入                           │
└───────────────┬─────────────────────────────────────────┘
                │  HTTPS + Bearer JWT
                ▼
┌─────────────────────────────────────────────────────────┐
│  FastAPI backend (api/)                                 │
│  • /api/archetype-bundles   (8 个 bundle 的远程 overlay)   │
│  • /api/generate            (selfie + archetype_id → 化妆图)│
│  • /api/quiz-results        (PSR 测试历史持久化)            │
│  • /api/generations         (用户作品收藏/删除)             │
│  • /api/redeem + /api/subscription/*  (增长/订阅, 未激活)   │
│  • /admin/sync-sephora     (Cloud Scheduler 日产品同步)    │
└───────────────┬─────────────────────────────────────────┘
                │  Supabase SDK (service role)
                ▼
┌─────────────────────────────────────────────────────────┐
│  Supabase (supabase/migrations/)                        │
│  表: users / templates / products / generations          │
│       archetype_bundles / quiz_results / referral_codes  │
│  Bucket: user_uploads / generations                      │
│  Auth: 匿名 signIn (JWT, 本地 JWKS 验证)                   │
└───────────────┬─────────────────────────────────────────┘
                │
                ▼
        Gemini 2.5 Flash Image · Sephora via RapidAPI
```

**核心解耦原则：**

- **内容 vs 壳：** 所有 archetype 可变内容（title / subtitle / aboutYou / prompt / picks / palette）走 Supabase `archetype_bundles` 热更，改内容不用发 app 版本。app 里 ship 一份 [assets/archetype_bundles.json](assets/archetype_bundles.json) 作为离线 seed。
- **ID 永不改名：** 8 个 `psr_<P><S><R>` 是产品主键，历史/作品/测试都指向它；title 可改、prompt 可换、ID 不动。
- **生成任务跨屏持久：** `GenerationsStore` 提升到 app root 作用域，Gemini 生成期间用户可以随意返回其他页面，全局 banner 持续显示进度，完成后一点回原屏幕看结果。

---

## 二、本地启动

```bash
# 前端
flutter pub get
flutter run -d "iPhone 17 Pro"

# 后端 (另开终端)
python3 -m venv .venv && .venv/bin/pip install -r api/requirements.txt
cp api/.env.example api/.env  # 填 Supabase + Gemini 等 key
set -a && source api/.env && set +a
.venv/bin/uvicorn api.main:app --port 8000

# Supabase 初次配置
supabase link --project-ref <ref>
supabase db push
python scripts/seed_supabase.py  # 种 13 templates + 8 bundles
```

详细步骤见 [docs/supabase-setup.md](docs/supabase-setup.md)。

---

## 三、目录与文件说明

### 根目录配置

| 文件 | 用处 | 必要性 |
|---|---|---|
| `README.md` | 本文件 | 高 |
| `pubspec.yaml` | Flutter 依赖清单 + asset 注册 | 必备：Dart/Flutter 工程根 |
| `pubspec.lock` | 依赖版本锁定 | 必备：构建可复现 |
| `analysis_options.yaml` | Dart lint 规则（`package:flutter_lints/flutter.yaml`） | 中：CI/编辑器静态检查 |
| `.gitignore` | 排除 build 产物、secrets（`api/.env`、`.venv/` 等） | 必备 |
| `.metadata` | Flutter CLI 项目元信息（不要手动改） | 必备：Flutter 脚手架要用 |
| `Dockerfile` | `api/` 的 Cloud Run 镜像定义（Python 3.11-slim） | 高：生产部署入口 |
| `cloudbuild.yaml` | GCP Cloud Build CI：push → 镜像 → Cloud Run deploy | 高：自动化发版 |
| `beauty_persona.iml` | JetBrains IDE module（IntelliJ/Android Studio 用） | 低：非 JetBrains 用户可删 |
| `.flutter-plugins-dependencies` | Flutter 自动生成的 plugin 列表 | 必备（自动生成） |
| `.vscode/settings.json` | VS Code 工作区设置 | 低：个人编辑器 |

---

### `lib/` —— Flutter 应用源码

#### 入口

| 文件 | 用处 | 必要性 |
|---|---|---|
| `lib/main.dart` | App 入口：Supabase 初始化 + 匿名登录 + `ArchetypeScope`/`ResultsScope`/`GenerationsScope` 三层 InheritedNotifier + 启动时并发 `loadSeed`/`refresh`/`load` | 必备：整个 app 从这里起 |

#### `lib/app/models/` —— 纯数据模型

| 文件 | 用处 | 必要性 |
|---|---|---|
| `quiz.dart` | `QuizQuestion` + `PersonaDimension`（presence/softness/refinement）+ slider 标签 + 6 道问题常量 | 必备：PSR 测试的核心数据 |
| `persona_result.dart` | `PersonaResult`（id / takenAt / archetypeId / 3 分数）+ `computeResult()` 评分算法（6 题 → 8 分体 id）；**故意不含 title/subtitle/aboutYou**，内容实时从 repo 查 | 必备：测试结果的持久形态 + 八分体映射唯一实现 |
| `archetype_bundle.dart` | `ArchetypeBundle`（id / title / subtitle / aboutYou / focus[] / picks[] / imagePrompt）+ `FocusRow` + `Pick` + JSON 序列化 | 必备：热更新内容的载体 |
| `generation_job.dart` | `GenerationJob`（archetype_id / status / signedUrl / error）—— 4 个状态枚举（uploading/generating/complete/failed） | 必备：Gemini 异步任务的中心状态对象 |

#### `lib/app/data/` —— 数据层

| 文件 | 用处 | 必要性 |
|---|---|---|
| `env.dart` | 编译期常量：`SUPABASE_URL` / anon key / `API_BASE_URL`（支持 `--dart-define` 覆盖） | 必备：多环境配置 |
| `api_client.dart` | 薄 HTTP 壳：自动从 Supabase session 读 JWT 塞到 Authorization header；`getJson` / `postJson` 两个方法 | 必备：所有后端调用走这里 |
| `archetype_repository.dart` | `ArchetypeRepository extends ChangeNotifier`：`bundle(id)` 同步查 + `loadSeed()` 首帧 asset 载入 + `refresh()` 后台远程 overlay；`ArchetypeScope` InheritedNotifier | 必备：内容 ↔ 壳 解耦的唯一出口 |
| `sources/local_archetype_source.dart` | 从 `assets/archetype_bundles.json` 读种子（rootBundle），永远可用 | 必备：离线兜底 + 首帧渲染 |
| `sources/remote_archetype_source.dart` | GET `/api/archetype-bundles` 的 REST 客户端；任何错误返 null → seed 保持权威 | 必备：热更新通道 |

#### `lib/app/state/` —— 可观察状态

| 文件 | 用处 | 必要性 |
|---|---|---|
| `results_store.dart` | `ResultsStore extends ChangeNotifier` + `ResultsScope`；`add()` 同时写后端；`load()` 从 `/api/quiz-results` 拉历史；`seedMocksIfEmpty()` 离线兜底 3 条 mock | 必备：测试历史的持久数据源 |
| `generations_store.dart` | `GenerationsStore extends ChangeNotifier` + `GenerationsScope`；`startGeneration(archetypeId, selfie)` 一键跑完上传 + API 调用 + 状态通知；跨屏存活 | 必备：异步生成任务的单一真相源 |

#### `lib/app/services/` —— 外部能力封装

| 文件 | 用处 | 必要性 |
|---|---|---|
| `selfie_picker.dart` | 包装 `image_picker`：底部 sheet（Take photo / Choose from library / Cancel），前置摄像头默认；自动降采样到 1600x1600 + quality 85 防 Gemini 10MB 超限 | 必备：Phase 4 入口交互 |

#### `lib/app/screens/` —— 屏幕

| 文件 | 用处 | 必要性 |
|---|---|---|
| `splash_screen.dart` | 1.5s 开屏，pushReplacement 到 `MainShell` | 高：品牌首帧 |
| `main_shell.dart` | 四底栏（Home / Quiz / Journal / Profile）的壳 | 高：主导航容器 |
| `home_screen.dart` | "Your personas"：当前 archetype 大卡 + 历史 + Take quiz CTA；从 `ArchetypeScope` 查 title/subtitle | 必备：首页 |
| `quiz_screen.dart` | 6 道滑块问题 → `computeResult()` → 跳 Result；完成时 `ResultsStore.add()` 同步后端 | 必备：PSR 测试主交互 |
| `result_screen.dart` | Persona 身份页：Hero 大字标题 + 三维环形图 + aboutYou + "See my full look" CTA（触发 SelfiePicker + `GenerationsStore.startGeneration`） | 必备：测试结果呈现 + Phase 4 入口 |
| `full_look_screen.dart` | Gemini 化妆后图 + 底部产品 panel；Hero 绑定 `GenerationsStore.current`：uploading/generating shimmer → complete 签名 URL → failed 错误图 | 必备：生成结果的主 payoff |
| `journal_screen.dart` | 所有历史测试列表（从 `ResultsStore.history`） | 中：历史追溯 |
| `profile_screen.dart` | 用户信息 + 设置入口 | 中：目前是占位 |

#### `lib/app/ui/` —— 可复用组件

| 文件 | 用处 | 必要性 |
|---|---|---|
| `tokens.dart` | 单点品牌常量 `brand`（= `styleF2`）+ `AppRadius` / `AppSpace` / `AppShadow` / `AppText` + `buildBrandTheme()` | 必备：设计 token 总入口 |
| `glow_backdrop.dart` | 两层背景（LinearGradient 暖 → 冷 + RadialGradient 光晕），每屏 Stack 里放底层 | 必备：视觉品牌一致性 |
| `frosted_card.dart` | `FrostedCard`（BackdropFilter 模糊 + 白 0.35）+ `SolidCard`（白 + 柔阴影） | 必备：卡片组件复用 |
| `pill_button.dart` | `PillButton`（渐变主 CTA）+ `GhostButton`（纯文本） | 必备：主操作按钮 |
| `page_indicator.dart` | 动画 `PageDots` | 中：quiz 进度展示 |
| `glass_nav_bar.dart` | 底部四栏毛玻璃导航 | 必备：MainShell 基座 |
| `generation_banner.dart` | App 全局 pill 条：uploading/generating/complete/failed 四态；点击回 FullLook 页 | 必备：Phase 4 后台继续 UX |

#### `lib/styles/` —— 视觉规范历史

| 文件 | 用处 | 必要性 |
|---|---|---|
| `style_spec.dart` | `StyleSpec` 值类型：bg1/bg2/card/accent/ink 等颜色 + 字体 + 派生 gradient | 高：StyleSpec 引擎 |
| `specs.dart` | A–G + F2 八个 spec 常量（F2 APRICOT GLOW 是当前激活的）；其他作为非破坏性历史保留 | 高："永不覆盖 spec"规则，新想法加 styleF3 而非改 F2 |

---

### `assets/` —— 打包资源

| 文件 | 用处 | 必要性 |
|---|---|---|
| `archetype_bundles.json` | 8 个 archetype 的离线 seed（schemaVersion + bundles[]）；app 启动时 `LocalArchetypeSource` 读它 | 必备：离线 fallback + 首帧非空 |
| `images/` | 静态图片（`hero_selfie.jpg` 等 placeholder） | 高：FullLook 空态占位 |

---

### `api/` —— FastAPI 后端

从 `lumistudio-dev` fork 裁剪而来，去除了 Lumi 专属的 32-type Reading Generator 与 6-era Era Engine。

| 文件 | 用处 | 必要性 |
|---|---|---|
| `api/main.py` | FastAPI app + 所有路由定义（archetype-bundles / generate / quiz-results / generations / redeem / subscription / profile / admin-sync-sephora）+ `ensure_user_exists` 匿名登录自动建行 | 必备：后端唯一入口 |
| `api/requirements.txt` | Python 依赖（fastapi / supabase / google-genai / Pillow / PyJWT / requests 等） | 必备 |
| `api/.env.example` | Supabase / Gemini / RapidAPI / RevenueCat / cron 密钥模板 | 必备：新环境 bootstrap 指引 |
| `api/.env` | 实际运行期密钥（**gitignored**） | 必备本地开发 |

#### `api/core/` —— 基础设施

| 文件 | 用处 | 必要性 |
|---|---|---|
| `config.py` | Pydantic BaseSettings 加载 `.env`；校验 `SUPABASE_URL` / `GOOGLE_API_KEY` 等必填 | 必备：配置单入口 |
| `database.py` | 两个 Supabase client 单例：`supabase`（anon, RLS 强制）与 `supabase_admin`（service role, bypass RLS） | 必备：DB 访问统一层 |

#### `api/auth/` —— 身份验证

| 文件 | 用处 | 必要性 |
|---|---|---|
| `security.py` | Supabase JWT 验证：PyJWKClient 从 Supabase `/.well-known/jwks.json` 自动拉公钥；`get_current_user` 依赖 + `UserPayload` dataclass | 必备：所有受保护路由的 guard |

#### `api/schemas/` —— Pydantic 模型

| 文件 | 用处 | 必要性 |
|---|---|---|
| `request.py` | `GenerateRequest`（user_image_path + archetype_id）/ `RedeemRequest` / `UpdateNameRequest` / `SaveQuizResultRequest` | 必备：input 校验 |
| `response.py` | `ArchetypeBundle`（镜像 Dart 同名类） / `Pick` / `FocusRow` / `GenerateResponse` / `GenerationItem` / `QuizResultItem` | 必备：output 形状锁定 |

#### `api/services/` —— 业务逻辑

| 文件 | 用处 | 必要性 |
|---|---|---|
| `ai_painter.py` | 模型切换开关：默认 import `ai_painter_gemini.ai_painter` | 必备：一处切换 AI 后端 |
| `ai_painter_gemini.py` | 核心生成：下载 user_uploads 自拍 → 查 templates.ai_prompt → 调 Gemini → 上传 generations 桶 → 写 generations 表 → 返 1 小时 signed URL；`MOCK_AI=true` 时跳过 Gemini 返回原图 | 必备：整个 /api/generate 的心脏 |
| `template_manager.py` | 按 template_id 查 `templates.ai_prompt`（被 ai_painter 调用） | 必备：prompt 源 |
| `product_finder.py` | tag 匹配：按 `templates.product_tags` 从 `products` 表随机抽 3 个/tag；beauty_persona 里 `/api/generate` 不用它（用 bundle 的 4 个 curated picks），但 `/api/products` 留着备用 | 中：通用商品 API 后备 |
| `subscription_manager.py` | RevenueCat 双层订阅：`check_status_local`（极快本地查）+ `sync_with_revenuecat`（云端同步）；lazy expiration | 中：paywall 未启用但接好了 |
| `referral_manager.py` | 积分扣/返 + 6 字符邀请码原子 usage 计数（靠 `increment_usage` RPC）；一人一码终身 | 中：Growth 未启用但接好了 |

#### `api/admin_tools/` —— 管理脚本

| 文件 | 用处 | 必要性 |
|---|---|---|
| `sync_sephora.py` | Cloud Scheduler 每日 cron 从 RapidAPI 拉 Sephora 商品 upsert 到 `products` 表 | 必备：产品数据源活水 |
| `db_schema.py` | 本地脚本查 Supabase 表 schema（调试用） | 低 |
| `clear_templates_table.py` | 清空 templates 表（开发清场） | 低：谨慎使用 |
| `clear_templates_bucket.py` | 清空 templates storage bucket | 低 |
| `upload_template_image.py` | 手动上传某个 template 的预览图 | 低：手工工具 |
| `create_reading_history_table.sql` | （**Lumi 遗留**）已废弃，beauty_persona 不用 reading_history | 低：可以删 |

---

### `supabase/` —— 数据库迁移

| 文件 | 用处 | 必要性 |
|---|---|---|
| `config.toml` | Supabase CLI 本地项目配置 | 必备：`supabase link` 用 |
| `migrations/20260423000001_base_schema.sql` | 基础表：users / templates / products / generations / referral_codes + `increment_usage()` RPC + 全表 RLS | 必备：第 1 条迁移，整个 DB 的地基 |
| `migrations/20260423000002_beauty_persona.sql` | PSR 专属表：`archetype_bundles`（8 行 psr_xxx，FK 到 templates.id）+ `quiz_results`（用户测试历史） | 必备：beauty_persona 业务主表 |
| `migrations/20260423000003_storage_policies.sql` | storage.objects RLS policy：`user_uploads` 自己 folder insert/read/delete；`generations` 自己 folder read | 必备：客户端直传需要（初次踩坑就是这个） |
| `.temp/*` | supabase CLI 缓存（`project-ref`、版本等），不要手动编辑 | 必备：CLI 运行时产物 |

---

### `scripts/` —— 一次性工具

| 文件 | 用处 | 必要性 |
|---|---|---|
| `seed_supabase.py` | 新 Supabase 首次 seed：读 `tools/archetypes/cache/lumi_templates.json` 写 10 条 prompt 进 `templates`（叠加 `assets/look_bundles.json` 的 curation）；读 `assets/archetype_bundles.json` 进 `archetype_bundles`（带 primary_template_id γ 绑定） | 必备：新项目 bootstrap |

---

### `tools/archetypes/` —— 内容作者工具（Jupyter 工作流）

离线作者 8 个 archetype 的 Gemini prompt / focus 行 / 产品 picks，最终 `export_json()` 吐出 `archetype_bundles.json` 格式。不进 Flutter app 构建。

| 文件 | 用处 | 必要性 |
|---|---|---|
| `archetype_pipeline.py` | VSCode Interactive Window 主文件：8 个 archetype cell，每个 4 步（`step_prompt_multiface` / `step_focus` / `step_discover` / `step_picks`）+ `export_json()` cell；`TEMPLATE_MAP` 把 psr_xxx 映射到 Lumi template | 必备：内容迭代主工作台 |
| `requirements.txt` | pipeline 的 Python deps（google-genai / requests / Pillow / supabase / python-dotenv） | 必备：独立 venv |
| `.env.example` / `.env` | GOOGLE_API_KEY / RAPID_API_KEY / SUPABASE_URL / SUPABASE_KEY（**.env gitignored**） | 必备：API keys |
| `README.md` | pipeline 使用说明 | 高 |
| `lib/pipeline.py` | 4 步核心函数（step_prompt / step_focus / step_discover / step_picks / step_prompt_multiface）+ `DRAFTS` 全局累积器 + `export_json` | 必备：pipeline 腰椎 |
| `lib/gemini.py` | `generate_makeup(selfie, prompt)` —— Gemini 2.5 Flash Image 调用 + SHA-256 缓存 | 必备：内容生成 API 封装 |
| `lib/sephora_rapidapi.py` | RapidAPI 搜索包装 + 磁盘缓存 | 必备：pick 候选来源 |
| `lib/display.py` | Jupyter HTML 渲染器：`before_after` / `multiface_grid` / `focus` / `palette` / `discover_grid` / `picks_summary`；`_FOCUS_ICONS` emoji 映射 | 必备：Interactive Window 视觉反馈 |
| `lib/color_sample.py` | `sample_hex(url)` 从 swatch 图中位数采色 + 磁盘缓存 | 必备：palette 客观取色 |
| `lib/export.py` | `to_json(DRAFTS)` 生成 `archetype_bundles.json` schema 的字符串 | 必备：pipeline 最终产物 |
| `lib/__init__.py` | 空包标记 | 必备 |
| `cache/` | 所有 API 结果磁盘缓存（Gemini PNG + RapidAPI JSON + 样图 + 自定义 prompt *_v1.txt + Lumi 原始 JSON）；`cache/renders/<archetype>__<face>.png` 是多脸 QA 落盘（**.gitignored**） | 必备：零成本重跑 |
| `test_selfies/.gitkeep` | 自拍测试目录占位 | 低：保持目录存在 |
| `.ipynb_checkpoints/` + `.virtual_documents/` | Jupyter 自动缓存（**.gitignored**） | 低 |
| `anaconda_projects/db/project_filebrowser.db` | Jupyter 文件浏览器状态 | 低 |

---

### `docs/` —— 设计与运营文档

| 文件 | 用处 | 必要性 |
|---|---|---|
| `design-spec.md` | 品牌规范：typography / color / background / logo / 未决问题 —— **视觉改动前先读这个** | 高 |
| `3 screens.jpeg` | 设计 mockup，像素级参考 | 高：颜色采样基准 |
| `sample_colors.py` | 重新运行时从 mockup 重新采色，更新 `ref_annotated.png` | 高："永不肉眼猜 hex"规则 |
| `ref_annotated.png` | sample_colors.py 的产物，标注后的参考图 | 高：上一次采色结果 |
| `supabase-setup.md` | 新 Supabase 项目从零到 seed 的 6 步 checklist（哪些用户手动、哪些 CLI） | 必备：onboarding 路径 |
| `find_phones.py` | 辅助脚本（图像处理/测量） | 低：内容作者用 |
| `ui_reference/*.png` | 视觉参考（渐变样图等） | 低 |

---

### `test/` —— Flutter 测试

| 文件 | 用处 | 必要性 |
|---|---|---|
| `persona_scoring_test.dart` | PSR 评分契约：quiz 题形 + 打分公式 + 8 octant 映射 + neutral 边界（50% 算 Low） | 必备：业务核心逻辑守护 |
| `archetype_bundles_test.dart` | seed asset 守护：schema 版本 + 8 个 psr_xxx 主键完整 + fromJson/toJson round-trip | 必备：数据形状不退化 |

---

### `ios/` —— iOS 平台代码

大部分 Flutter 脚手架自动生成，改动点很少。

| 文件 | 用处 | 必要性 |
|---|---|---|
| `ios/Runner/Info.plist` | iOS app metadata；**手加了 `NSCameraUsageDescription` + `NSPhotoLibraryUsageDescription`** —— image_picker 没这两个 key 用户选图会崩 | 必备：Phase 4 的前置条件 |
| `ios/Podfile` | CocoaPods 插件依赖（supabase_flutter / image_picker / flutter 自身） | 必备 |
| `ios/Runner/AppDelegate.swift` | iOS 生命周期入口 | 必备（Flutter 自动生成） |
| `ios/Runner/SceneDelegate.swift` | iOS Scene 生命周期 | 必备（Flutter 自动生成） |
| `ios/Runner/Runner-Bridging-Header.h` | Swift ↔ Obj-C bridging | 必备 |
| `ios/Runner/GeneratedPluginRegistrant.{h,m}` | Flutter 插件注册（自动生成，**勿改**） | 必备 |
| `ios/Runner/Assets.xcassets/AppIcon.appiconset/` | app icon 各尺寸切图 | 必备：launcher 图标 |
| `ios/Runner/Assets.xcassets/LaunchImage.imageset/` | 启动图（白屏那一瞬） | 必备 |
| `ios/Runner/Base.lproj/LaunchScreen.storyboard`, `Main.storyboard` | iOS Launch Screen + 主 storyboard | 必备 |
| `ios/Flutter/AppFrameworkInfo.plist` / `Debug.xcconfig` / `Release.xcconfig` / `Generated.xcconfig` | Flutter iOS build 配置（大多 auto-gen） | 必备 |
| `ios/Flutter/flutter_export_environment.sh` | 构建期环境变量注入 | 必备 |
| `ios/Flutter/ephemeral/*` | 临时构建产物（**.gitignored**） | 低 |
| `ios/Runner.xcodeproj/*`, `ios/Runner.xcworkspace/*` | Xcode 项目结构（pod install 会更新） | 必备 |
| `ios/RunnerTests/RunnerTests.swift` | 默认 iOS 单元测试占位（我们没用） | 低：可删 |
| `ios/.gitignore` | iOS 特定 ignore（Pods/ / *.xcworkspace 内部等） | 必备 |

---

### `android/` —— Android 平台代码

| 文件 | 用处 | 必要性 |
|---|---|---|
| `android/app/src/main/AndroidManifest.xml` | App manifest（权限、activity 声明） —— **Android 发布前要手加相机/相册权限** | 必备：Android 运行基础 |
| `android/app/src/main/kotlin/com/beauty/persona/beauty_persona/MainActivity.kt` | Android app 入口（Flutter 自动生成） | 必备 |
| `android/app/build.gradle.kts` | App 模块 Gradle 配置（compileSdk / package name / signingConfigs） | 必备 |
| `android/build.gradle.kts` / `settings.gradle.kts` | 根 Gradle 配置 | 必备 |
| `android/gradle.properties` / `android/gradle/wrapper/*` / `android/gradlew*` | Gradle wrapper（固定构建版本） | 必备 |
| `android/local.properties` | 本地 SDK 路径（**gitignored 推荐**） | 必备本地 |
| `android/app/src/*/AndroidManifest.xml` | debug/profile/main 三套 manifest | 必备 |
| `android/app/src/main/res/mipmap-*/ic_launcher.png` | app launcher 图标各密度 | 必备 |
| `android/app/src/main/res/drawable*/launch_background.xml` / `values*/styles.xml` | 启动画面与主题 | 必备 |
| `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` | Flutter 插件注册（自动生成，**勿改**） | 必备 |
| `android/.gitignore` / `android/beauty_persona_android.iml` | Android ignore + IDE module | 必备 / 低 |

---

## 四、开发注意

几条容易踩的坑：

1. **Archetype ID 永不改名**：`psr_<P><S><R>` 是 Supabase 主键 + 历史 FK，改名会孤立所有 `quiz_results` 与 `generations` 行。
2. **不要把 archetype 内容写回 Dart 常量**：所有 title/subtitle/aboutYou/focus/picks/prompt 都在 `assets/archetype_bundles.json` + Supabase 里。旧的 `lib/app/models/archetype.dart` 在 content/shell 拆分时已删，不要复活。
3. **`ArchetypeScope.of(context).bundle(id)` 可能返 null**：boot 帧 seed 未加载完时；用 `?.title ?? ''` 兜，不要 `!`。
4. **Storage RLS 必须先建 policy 再用客户端直传**：否则 `supabase.storage.upload()` 会抛 `new row violates row-level security policy (403)`。见 `migrations/20260423000003_storage_policies.sql`。
5. **Positioned 必须是 Stack 直接子**：包 `.animate()` 会在运行时断 `ParentDataWidget` 契约。
6. **Google Fonts 运行时加载**：`flutter run` 首次每种字体需要网络；无网时会 fallback 系统字体。
7. **iOS Info.plist 必须有相机/相册 usage description**：image_picker 在选图时会读，没 key 会闪退。

---

## 五、当前进度

- **Phase 1** · 后端 fork + 裁剪 + Supabase migrations + seed — **done**
- **Phase 2** · 数据层（archetype_bundles / quiz_results）+ 新增 endpoints — **done**
- **Phase 3** · Flutter 接 supabase_flutter + 匿名登录 + 远程 overlay + quiz 同步 — **done**
- **Phase 4** · 自拍选图 + /api/generate 端到端（MOCK_AI 模式验证）+ 全局后台 banner — **done**
- **Phase 5** · RevenueCat 订阅 + email/OAuth auth 升级 — **未启动**（代码已接好，未激活）
- **未来** · FullLookScreen 底部 panel 接 archetype bundle 的真实 focus/picks/palette（目前仍 hardcoded）
