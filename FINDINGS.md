# FINDINGS

Things this repository assumed, tested, and had to change. Newest first.

Every entry follows the same shape: what was believed, what was found, what changed.
Everything here was observed. Nothing here was reasoned into existence.

**F1 through F8** come out of building the product between April and July 2026,
reconstructed from commit history, code comments and the fix attempts recorded against
each defect. **F9 through F11** come from rebuilding this repository's checks on
2026-09-15.

Two worth reading if you read only two:

- **F6** is the hardest defect in this repository. Eleven attempts, five recurrences,
  six weeks. It survived that long because the thing being protected and the thing
  being painted were keyed differently, and nothing in the system could tell.
- **F3** is eight attempts across three days on a payments path, including one commit
  that reverts the one before it.

---

## Index

★ marks the two called out above. Cost is attempts and recurrences as recorded
against the defect, not elapsed effort.

| | Finding | When | Cost |
| --- | --- | --- | --- |
| [**F11**](#f11--the-throttle-was-renamed-and-three-comments-kept-pointing-at-the-old-name) | The throttle was renamed and three comments kept the old name | 2026-09-15 | 4 months unread |
| [**F10**](#f10--there-was-something-in-test-that-was-not-a-test) | There was something in `test/` that was not a test | 2026-09-15 |  |
| [**F9**](#f9--the-suite-had-been-red-for-114-days-and-nothing-reported-it) | The suite had been red for 114 days | 2026-09-15 | 114 days unseen |
| [**F8**](#f8--the-framework-picked-its-behavior-by-reference-identity-and-half-an-override-turned-it-off-silently) | Reference identity, and half an override turned it off silently | 06-06 → 07-09 | 8 attempts · 3 recurrences · 5 weeks |
| [**F7**](#f7--client-side-debounce-is-not-idempotency) | Client-side debounce is not idempotency | 06-18 | 4 attempts |
| [**F6**](#f6--an-image-pin-protects-the-exact-cache-key-that-is-painted-and-it-was-not-the-one-being-painted) | ★ The pin protected a different key than the one painted | 04-29 → 06-09 | **11 attempts · 5 recurrences · 6 weeks** |
| [**F5**](#f5--the-platform-text-engine-does-not-infer-the-weight-axis-and-the-simulator-hides-it) | CoreText does not infer the weight axis, and the simulator hides it | 04-25 → 05-25 | 8 attempts · 2 recurrences |
| [**F4**](#f4--an-idempotency-guard-has-to-outlive-the-user-row-it-points-at) | An idempotency guard has to outlive the user row | 05-15 → 05-24 | 2 attempts |
| [**F3**](#f3--four-independent-breaks-behind-one-screen-and-the-fix-was-to-stop-guessing) | ★ Four independent breaks behind one screen | 05-12 → 05-14 | 8 attempts · 4 recurrences · 3 days |
| [**F2**](#f2--the-migration-was-recorded-as-applied-and-its-alter-had-never-run) | Recorded as applied, and the ALTER had never run | 05-11 → 05-12 | 2 attempts · 1 recurrence |
| [**F1**](#f1--a-dev-bypass-flag-shipped-to-production-and-returned-200-the-whole-time) | A dev bypass flag shipped to production, returning 200 | 04-25 → 04-27 | 3 attempts |

---

## F11 · The throttle was renamed, and three comments kept pointing at the old name

**2026-09-15** · verification layer · found by the first analyzer run that was allowed to fail the build

**What was believed.** `EntitlementStore` throttles subscription syncs with a `_syncing`
lock. Three comments in the file say so, including the one explaining why it is safe for
the RevenueCat listener to fire `syncSubscriptionAndRefresh()` on every CustomerInfo
update.

**What was found.** `flutter analyze` reported `_syncing` as an unused field. The field
was declared and assigned in two places and **never read anywhere**.

The first reading of that is alarming and wrong: it looks like the throttle was deleted
and the comments were left behind. It was not. The throttle was **replaced**, and
improved, on 2026-05-14:

```dart
Future<void> syncSubscriptionAndRefresh() async {
  final pending = _syncFuture;
  if (pending != null) return pending;   // concurrent callers join this
  ...
```

The old `if (_syncing) return;` was a silent no-op: a caller awaiting the sync got an
immediately-resolved future and read stale state on the next line. The replacement
coalesces instead, so a second caller joins the in-flight future and actually waits.
That upgrade is correctly documented where it happened.

**So the mechanism was never missing. The attribution was wrong.** Two comments
elsewhere in the file still credited `_syncing`, and the dead field kept those
references looking live.

**Why that is worse than a plain stale comment.** The next person to read
`_onSubscriptionChanged` learns that listener storms are "throttled by the `_syncing`
lock", goes looking for where `_syncing` is read, finds nothing, and has two ways to be
wrong: conclude there is no throttle and add a redundant one, or conclude the comment is
noise and stop trusting the other comments in a 1,174-line file that is the most
defect-dense in the repo.

**What changed.** The field and both assignments are gone, along with the outer
`try/finally` that existed only to reset it. The two comments now name `_syncFuture` and
describe coalescing rather than locking. The comment at the definition of
`syncSubscriptionAndRefresh`, which records the 2026-05-14 upgrade, was accurate and was
left alone.

**Why it surfaced today and not in May.** The warning had been in every `flutter analyze`
run since the refactor. Nothing ever failed a build on it, because until today nothing
ran analyze as a gate (F9). It took making the analyzer able to say no for a four month
old warning to be read.

---

## F10 · There was something in test/ that was not a test

**2026-09-15** · verification layer

**What was believed.** `test/splash_preview_test.dart` was a test, because of where it lived
and what it was called.

**What was found.** It contains no assertions. It renders `SplashScreen` and writes a PNG to
`preview/splash.png`, as a faster substitute for `flutter run` when iterating on layout. Its
own header says so. Because it sat in `test/`, `flutter test` compiled it, and its compile
failure (F9) turned the whole suite red while the fifteen real assertions passed throughout.

**What changed.** Moved to `tools/ui_preview/splash_preview.dart`, reachable through
`make preview`. It was not repaired into a passing test, because a file that asserts nothing
should not get a vote on whether the build is green. After the move, a green `make check`
means fifteen assertions passed, not fourteen plus a screenshot.

Its header also claimed `google_fonts` fetches over the network on first paint. Fonts became
bundled static assets in May 2026 (F5). That note had been wrong for four months.

---

## F9 · The suite had been red for 114 days and nothing reported it

**2026-09-15** · verification layer · defect introduced 2026-05-24

**What was believed.** The test suite passed.

**What was found.** `test/splash_preview_test.dart` had not compiled since `590444d`
(2026-05-24), when `SplashScreen` gained a required `bootstrap` parameter and the file that
constructs it was not updated:

```
test/splash_preview_test.dart:42:33: Error: Required named parameter 'bootstrap' must be provided.
              home: SplashScreen(),
lib/app/screens/splash_screen.dart:36:9: Context:
  const SplashScreen({super.key, required this.bootstrap});
```

The file was last touched on 2026-05-06, eighteen days before the parameter was added. It
stayed broken for **114 days**.

**Why nobody saw it.** There was no command that ran the suite. Not in CI (there is no CI),
not in a script, not in a documented workflow. The check existed as files on disk and was
never executed.

**What changed.** The signature was fixed, the file was moved out of `test/` (F10), and
`make check` now runs `flutter analyze` and `flutter test` as one gate.

**The lesson, stated the other way around.** A check that has never been observed to fail is
decoration. A check that nothing ever runs is worse: it can fail for four months and report
nothing at all.

---

## F8 · The framework picked its behavior by reference identity, and half an override turned it off silently

**2026-06-06 to 2026-07-09** · navigation · 8 attempts, 3 recurrences, 5 weeks

**What was believed.** Overriding `buildTransitions` on a `PageTransitionsBuilder` is how you
customize a transition. The iOS back-swipe parallax, where the page underneath slides in as
you drag, would keep working.

**What was found.** Since Flutter 3.27 the below-page parallax is selected by a **reference
identity check on `delegatedTransition`**. The base class returns `null` for it. Overriding
only `buildTransitions` therefore opted **every route in the app** out of the delegated
parallax, with no error, no warning, and no compile failure.

Three independent causes had stacked onto one symptom over five weeks: a page-snapshot
performance optimization that rasterized the underneath page and froze it, a hand-rolled
`PageRouteBuilder` on the splash to MainShell push, and MainShell being pushed as a
`CupertinoPageRoute` from splash but a `MaterialPageRoute` from every go-home button. The
same swipe behaved three different ways depending on how the user had arrived.

**The attempts that did not hold.** Restricting the snapshot to the animating page fixed the
freeze but left splash to MainShell with no parallax at all (`3ed4de8`). Re-applying
Cupertino's secondary slide directly on MainShell patched the symptom without touching the
route type (`837130e`). Making splash push a Cupertino subclass fixed one entry point while
the go-home buttons still pushed Material (`225c419`).

**What changed.** `0789768` funnels every MainShell push through a single `ShellRoute` whose
`delegatedTransition` is one distinct static reference, with the invariant written in the
file next to it.

**Lesson.** When a framework selects behavior by reference identity, every entry point has to
push through one route class. Funnel it; do not patch each caller.

---

## F7 · Client-side debounce is not idempotency

**2026-06-18** · payments, generation path · 4 attempts

**What was believed.** Disabling the CTA while a generation is running prevents a double
charge.

**What was found.** `POST /api/generate` had no server-side at-most-once guarantee. A network
retry, a proxy replay, or a re-tap arriving from a different screen ran a fresh Gemini call
and debited the entitlement bucket again. Three layers of client-side guard each caught a
narrower case than the last and none of them closed it:

| Attempt | Guard | Why it was not enough |
| --- | --- | --- |
| 1 | Per-screen UI boolean | Cross-screen re-entry bypassed a screen-local flag |
| 2 | Store-level `_isDuplicateInFlight` | Transport and proxy replays still reached the server twice |
| 3 | Retry policy excluding POST | Prevents self-inflicted duplicates only |
| 4 | **Server-side idempotency key** | **Held** |

**What changed.** `aba6e96` plus a migration: a nullable `client_request_id` with a partial
unique index on `(user_id, client_request_id)`. The handler dedups on it and returns the
existing generation with a fresh signed URL and no charge.

**The store-level guard was kept, not deleted.** Its comment still reads "the backend has no
idempotency key", which was true when it was written in attempt 2. It stayed because it is
now the first line rather than the only line.

**Note on scope.** This is the **generation debit** path. The purchase grant path is a
separate mechanism with a separate key (F4), settled a month earlier. The two are not the
same guarantee and should never be described as one.

---

## F6 · An image pin protects the exact cache key that is painted, and it was not the one being painted

**2026-04-29 to 2026-06-09** · image cache · 11 attempts, 5 recurrences, 6 weeks

**What was believed.** Pinning a decoded bitmap in the image cache keeps it from being
evicted, so it will not flash white when the user navigates back to it.

**What was found.** The pin warmed the **full-size** cache entry while the widget painted a
`memCacheWidth`-resized bitmap, which is a **different key**. The pin was real, the eviction
was real, and they were about two different objects. From the record: *pinned the wrong
(full-size) entry, undiscovered for six weeks.*

Two further key mismatches sat underneath it. The signed-URL token was part of the cache key,
so every token rotation invalidated the key on `loadHistory`. And full-bleed photos were
decoded at source size, so the memory pressure that caused the eviction was itself avoidable.

**The scale of it.** Eleven attempts, nine commits, six weeks, across Wardrobe tiles, Gallery
tiles, the Profile avatar and the FullLook hero. It was worst after the in-app Sephora browser
ran, because that purged the decoded-image cache. Fixing it needed a database migration and a
backfill script for a base64 WebP placeholder column.

**What changed.** `b77eb7c` threads one `_tileMemCacheWidth` through display, pin and precache
so all three agree on the key. `b2ad07a` downsamples full-bleed photos and paints the
placeholder as an always-present base. The final key is stable by construction: a generation
id, or the URL with the token stripped.

**Lesson.** An image pin only protects the exact cache key that is painted. Thread the decode
dimensions through display, pin and precache together, or you are protecting something nobody
is looking at.

---

## F5 · The platform text engine does not infer the weight axis, and the simulator hides it

**2026-04-25 to 2026-05-25** · typography · 8 attempts, 2 recurrences

**What was believed.** Setting `TextStyle.fontWeight` produces that weight. A variable font
file covers every weight it declares.

**What was found.** **iOS CoreText on a real device does not infer the variable-font `wght`
axis from `TextStyle.fontWeight`.** It renders the file's default instance instead. A plain
`Text` widget and an identical spec inside a `TextSpan` rendered at different weights on the
same screen. `TextStyle.merge` also silently drops `fontVariations`, so theme-driven text
carried no axis at all.

**None of this reproduces on the simulator.** Every attempt looked correct in development and
wrong on the device, which is why it took three separate font-delivery architectures and a
month to settle.

**Three architectures, in order.** `google_fonts` fetching at runtime, which hit an iOS
cold-cache weight bug. Bundled variable fonts with no weight metadata, which rendered the
default instance on device. Then `f359898`: abandon variable fonts entirely and ship **nine
instanced static `.ttf` files**, each registered with an explicit `weight:` and `style:`.

**What changed.** One static file per weight, so the platform never has to interpolate. The
fix still had to be applied site by site as each one was spotted, and the record notes that no
systemic guard was added afterward.

**Lesson.** Stop fighting a platform text engine with workarounds. Remove the interpolation
step instead of correcting for it.

---

## F4 · An idempotency guard has to outlive the user row it points at

**2026-05-15 to 2026-05-24** · payments, purchase path · 2 attempts

**What was believed.** Account deletion and purchase deduplication are independent features.
Deleting a user should cascade their rows away; that is what the cascade is for.

**What was found.** The uniqueness constraint on `credit_pack_purchases.rc_transaction_id`
**is** the idempotency guard for credit grants. `grant_user_credits()` inserts with
`on conflict (rc_transaction_id) do nothing`, so a replayed RevenueCat webhook grants nothing.
The Apple-mandated account-deletion path (Guideline 5.1.1(v)) cascade-deleted those rows. With
the row gone, the same transaction id no longer conflicts, the insert succeeds, and the full
pack is granted again. Delete account, replay the webhook, get free credits, repeatably.

Both halves were individually reasonable. The exploit only exists in their combination, which
is why neither review caught it.

**How it was found.** By reading the two code paths and following what each does to the same
table, not from a production incident. No evidence exists that it was ever exploited.

**What changed.** Migration `20260524000001`: `user_id` becomes nullable and the foreign key
switches from `ON DELETE CASCADE` to `ON DELETE SET NULL`, so the ledger row survives the user,
anonymized. It is no longer joinable to a person, it stays hidden from every client through the
existing RLS policy (`auth.uid() = user_id` is never true for a NULL), and it still guards its
transaction id.

**Two details worth keeping.** The migration drops the old constraint **by column rather than by
name**, so a stale cascading foreign key can never silently survive the swap and reopen the hole.
And it documents an intended consequence rather than hiding it: unused pay-as-you-go credits do
not survive account deletion, because consumables are not Apple-restorable, and the delete dialog
warns the user before they confirm.

---

## F3 · Four independent breaks behind one screen, and the fix was to stop guessing

**2026-05-12 to 2026-05-14** · payments, subscription sync · 8 attempts, 4 recurrences, 3 days

**What was believed.** A subscriber who has paid Apple is a subscriber. The sync from
RevenueCat would reflect that.

**What was found.** Paying users stayed locked out of the product they had just bought, and it
was never one bug. Four independent breaks rendered as the identical screen: user pays, user
still sees the paywall. Every fix fell through to the next one and looked like it had not
worked.

The chain has four parties. Apple is the source of truth, RevenueCat is a normalized cache of
Apple, the `users` table is a cache of RevenueCat written by either a webhook or a
client-triggered sync, and the Flutter client keeps its own cache on top of that. Every link
had its own failure.

**The two that are worth the retelling.** The entitlement identifier was hardcoded and drifted
from a mutable dashboard string: `3e5b342` changed it from `pro` to `vip` to match the
dashboard, and `804fdf7`, **the same day**, changed it back to `pro` because the dashboard had
been renamed again. And the V2 response parser was written against a **guessed schema**: it read
field names that do not exist in RevenueCat's live response, so everything parsed as `None`
while reporting success.

**What ended it.** `fc8b3cb` rewrote the parser against the schema **verified by dumping the raw
JSON out of Cloud Run production logs**, with epoch-millisecond normalization and
duration-bucket period inference. Then `b90b591` made the backend's cached reason authoritative:
on divergence, invalidate the RevenueCat SDK cache and refetch both sides in parallel, instead of
trusting whichever cache answered first.

**Evidence.** Nine commits over three days, `1156086` through `b90b591`, one of which (`804fdf7`)
is a straight revert of the one before it.

**Lesson.** Never guess a third-party response schema and never hardcode a mutable dashboard
string. Dump the raw payload from production and parse against what the API actually returns.

---

## F2 · The migration was recorded as applied, and its ALTER had never run

**2026-05-11 to 2026-05-12** · migrations · 2 attempts, 1 recurrence

**What was believed.** A row in `schema_migrations` means that migration ran.

**What was found.** Migration `20260511000002` was registered as applied while its
`drop column free_credits` never executed. Nothing errored. The column survived, and every fresh
insert kept re-creating it with a default of 3.

**What changed.** `20260512000001` ships a fresh migration doing `drop column if exists`
idempotently, rather than hand-correcting the bookkeeping to match reality.

**Lesson.** Never hand-edit migration bookkeeping. Ship a fresh idempotent migration, because
the bookkeeping is a claim about the schema and the schema is the only thing that can settle it.

---

## F1 · A dev bypass flag shipped to production and returned 200 the whole time

**2026-04-25 to 2026-04-27** · config and deploy · 3 attempts

**What was believed.** `MOCK_AI` is a local development convenience. Production obviously calls
the real model.

**What was found.** `MOCK_AI=true` was baked into the `--set-env-vars` line of the Cloud Run
deploy step (`beb57be`) and was live on the production service. **Every generation returned the
user's own selfie back to them.** It was discovered incidentally, while dumping Cloud Run
environment variables during an unrelated subscription investigation.

**Why nothing caught it.** The service was healthy. Requests returned 200. Latency looked
better than usual, because no model was being called. There is no log line for "returned the
wrong thing successfully".

**What changed.** `6c613bb` flipped it to false. The follow-up was recorded as a manual
pre-submission checklist item and **not enforced in code or deploy config**, which the record
itself flags as the weak part of the fix.

**Lesson.** A dev bypass flag must default to off in the deploy configuration. A wrong value
that still returns 200 is invisible in logs, so it cannot be caught by watching for errors; it
can only be caught by not allowing the value.
