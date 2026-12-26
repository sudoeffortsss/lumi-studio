# Findings

Things this repository assumed, tested, and had to change. Newest first.

Every entry follows the same shape: what was believed, what was found, what changed.
Each cites the code or the commits it comes from.

**F1 through F8** come out of building the product between April and July 2026,
reconstructed from commit history, code comments and the fix attempts recorded against
each defect. **F9 through F11** come from rebuilding this repository's checks on
2026-09-15. **F12**, and the parts of F6 and F7 dated December 2026, come from reading it all again
before publishing it. The service had stopped by then, so none of those fixes ran in
production.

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
| [**F12**](#f12--the-apps-own-key-could-hand-out-credits) | The app's own key could hand out credits | 2026-12-25 | live May to September |
| [**F11**](#f11--the-throttle-was-replaced-and-two-comments-kept-pointing-at-the-old-name) | The throttle was replaced and two comments kept the old name | 2026-09-15 | 4 months unread |
| [**F10**](#f10--there-was-something-in-test-that-was-not-a-test) | There was something in `test/` that was not a test | 2026-09-15 |  |
| [**F9**](#f9--the-suite-had-been-red-for-114-days-and-nothing-reported-it) | The suite had been red for 114 days | 2026-09-15 | 114 days unseen |
| [**F8**](#f8--the-framework-picked-its-behavior-by-reference-identity-and-half-an-override-turned-it-off-silently) | Reference identity, and half an override turned it off silently | 06-06 → 07-09 | 8 attempts · 3 recurrences · 5 weeks |
| [**F7**](#f7--client-side-debounce-is-not-idempotency) | Client-side debounce is not idempotency | 06-18 | five guards, the last on 12-25 |
| [**F6**](#f6--an-image-pin-protects-the-exact-cache-key-that-is-painted-and-it-was-not-the-one-being-painted) | ★ The pin protected a different key than the one painted | 04-29 → 06-09 | **11 attempts · 5 recurrences · 6 weeks** |
| [**F5**](#f5--the-platform-text-engine-does-not-infer-the-weight-axis-and-the-simulator-hides-it) | CoreText does not infer the weight axis, and the simulator hides it | 04-25 → 05-25 | 8 attempts · 2 recurrences |
| [**F4**](#f4--an-idempotency-guard-has-to-outlive-the-user-row-it-points-at) | An idempotency guard has to outlive the user row | 05-24 | caught before it shipped |
| [**F3**](#f3--four-independent-breaks-behind-one-screen-and-the-fix-was-to-stop-guessing) | ★ Four independent breaks behind one screen | 05-12 → 05-14 | 8 attempts · 4 recurrences · 3 days |
| [**F2**](#f2--the-migration-was-recorded-as-applied-and-its-alter-had-never-run) | Recorded as applied, and the ALTER had never run | 05-11 | 2 attempts · 1 recurrence |
| [**F1**](#f1--a-dev-bypass-flag-shipped-to-production-and-returned-200-the-whole-time) | A dev bypass flag shipped to production, returning 200 | 04-25 → 05-14 | 3 attempts |

---

## F12 · The app's own key could hand out credits

**2026-12-25** · payments, database permissions · found by reading the migrations again before
publishing them

**What was believed.** Only the backend changes credits. It checks the purchase, then calls
`grant_user_credits()` with the service role.

**What was found.** The database never required the backend. `grant_user_credits()` takes the user
id and the amount as arguments, runs with its owner's rights, and was granted to every signed-in
user. `consume_user_credit()` and `grant_feedback_bonus()` were the same. The `users update own`
policy also let a signed-in user rewrite their own row, balance included. The key needed to reach
all of this ships inside the app, as it is meant to, so anyone who took it out of the app could
have given themselves credits. It was that way from May 2026 until the service stopped.

**How it was confirmed.** By running the 26 migrations on a local Postgres and acting as a user.
Granting 50 credits worked, with or without signing in. So did setting the balance to 9999.

**What changed,** after the service had stopped. `20261225000001_credits_backend_only.sql` closes the
functions to everyone but the service role and drops the policy. In the same local run none of those
calls changes anything any more, and the backend's own calls still work. `make test-db` tries them
again on every push.

**The second way in.** `/api/credits/purchase` took the app's word when RevenueCat had not listed a
purchase yet. The same transaction id never paid twice, but an invented one was new every time, so
a signed-in user could give themselves a pack that way too. That was probably not the rare case it
was written for. To look for a purchase, the backend asked only version 1 of RevenueCat's API, and
three days before this shipped that version had answered its key with a 403 (`ea7b9dc`). An honest
purchase could go wrong as well: if RevenueCat's SDK returned no id, the app sent an empty one, and
a pack of 20 would have become 40, once for the empty id and once for the real one.

**What changed.** The endpoint only writes the report down: which pack, and how long ago Apple's
sheet opened. Credits are added when RevenueCat lists the purchase, on whichever version of its API
takes the key, under the App Store's own transaction id, which both versions give. The answer is
"pending" until the ledger has a purchase of that pack from after the sheet opened, so an older one
never stands in for it, and for three days every entitlement read asks again.
`api/tests/test_credit_purchase.py` runs each case with both versions: an invented purchase, a late
one, the same pack twice, and RevenueCat or the database failing halfway.

**The same key, other doors.** The app never touches a table, it goes through the backend. Its key
could all the same: anyone could read `templates`, which holds the prompt of every look, and a
signed-in user could edit the rows of their own looks, the path of the photo included, which the
backend then signed. `20261226000001_tables_backend_only.sql` drops every policy on a table and
takes the rights away. `/api/generate` also took any path as the selfie, and read it with a key that
opens every folder. It has to be the caller's own now (`api/tests/test_whose_photo.py`).

**Lesson.** The migration's own comment said the caller was responsible for checking the user id.
The backend was never the only caller, so the function has to refuse for itself. And what the app
says about money is a report to check, not a fact to act on.

---

## F11 · The throttle was replaced, and two comments kept pointing at the old name

**2026-09-15** · verification layer · found by the first analyzer run that was allowed to fail the build

**What was believed.** `EntitlementStore` throttles subscription syncs with a `_syncing`
lock. Two comments in the file say so, including the one explaining why it is safe for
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
  if (pending != null) return pending;
  ...
```

The old `if (_syncing) return;` was a silent no-op: a caller awaiting the sync got an
immediately-resolved future and read stale state on the next line. The replacement
coalesces instead, so a second caller joins the in-flight future and actually waits.
That upgrade is correctly documented where it happened.

**So the mechanism was never missing. The attribution was wrong.** The two comments
still credited `_syncing`, and the dead field kept those
references looking live.

**Why that is worse than a plain stale comment.** The next person to read
`_onSubscriptionChanged` learns that listener storms are "throttled by the `_syncing`
lock", goes looking for where `_syncing` is read, finds nothing, and has two ways to be
wrong: conclude there is no throttle and add a redundant one, or conclude the comment is
noise and stop trusting the other comments in a file of roughly 1,160 lines that is the most
defect-dense in the repo.

**What changed.** The field and both assignments are gone, along with the outer
`try/finally` that existed only to reset it. The two comments now name `_syncFuture` and
describe coalescing rather than locking. The comment at the definition of
`syncSubscriptionAndRefresh`, which records the 2026-05-14 upgrade, was accurate and was
left alone.

**Why it surfaced in September and not in May.** The warning had been in every `flutter analyze`
run since the refactor. Nothing ever failed a build on it, because until then nothing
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
failure (F9) turned the whole suite red while the fifteen real test cases passed throughout.

**What changed.** Moved in `277e363`, now `app/tool/splash_preview.dart`, reachable through
`make preview`. It was not repaired into a passing test, because a file that asserts nothing
should not get a vote on whether the build is green. At the time, a green `make check` then
meant fifteen test cases and forty-three written assertions passed (77 executed, because two
of them sit inside loops), with nothing left in `test/` that
cannot fail.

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

**Why nobody saw it.** Nothing ran the suite unless someone chose to. The broken file's own
header said to run `flutter test`, so the command was known; what did not exist was
anything that ran it without being asked. The only pipeline in the repository then was a Cloud
Build deploy that ran no tests. The check sat as files on disk and was never executed.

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

**What changed.** `0789768` funnels six of the eight MainShell pushes through a single
`ShellRoute` whose `delegatedTransition` is one distinct static reference, with the invariant
written in the file next to it. `onboarding_selfie_screen.dart`'s two pushes were converted
in the next commit, `fcf13a6`, as `0789768`'s own message says they would be.

**Lesson.** When a framework selects behavior by reference identity, every entry point has to
push through one route class. Funnel it; do not patch each caller.

---

## F7 · Client-side debounce is not idempotency

**2026-06-18 to 2026-12-25** · payments, generation path · five guards, two of them on the server

**What was believed.** Disabling the CTA while a generation is running prevents a double
charge.

**What was found.** `POST /api/generate` had no server-side at-most-once guarantee. A network
retry, a proxy replay, or a re-tap arriving from a different screen ran a fresh Gemini call
and debited the entitlement bucket again. Every guard catches a narrower case than it looks like
it does:

| | Guard | What gets past it |
| --- | --- | --- |
| 1 | Per-screen UI boolean | Re-entry from another screen |
| 2 | Store-level `_isDuplicateInFlight` | A copy resent by the transport or a proxy |
| 3 | Retry policy that never resends a POST after a timeout or a 5xx | A POST resent after a dropped connection |
| 4 | Idempotency key, looked up by the server | Two copies that overlap in time, and a new attempt after a timeout |
| 5 | **The key claimed before the work, and saved together with the look** | A request without a key, which only old versions of the app sent |

**What changed in June.** `aba6e96` added guards 2 to 4 together, with a partial unique index on
`(user_id, client_request_id)`. The lookup took no lock, and the key was written on the row only
after the generation had returned.

**What changed in December,** after the service had stopped. Two copies that overlapped both found no row. Run side by side in a
test, the June code called the model twice, made two looks and spent two tries. Now the first copy
writes a row in `generation_requests` before it starts, and the second one waits and gets the same
look (`api/services/generation_requests.py`). If the first copy fails, the second takes over. If its
server dies, the row stops counting after two minutes.

That part only saves a model call. What protects the user is that the look is saved with its key,
the database refuses a second look with the same key, and the charge comes after that. So when a
slow copy is given up on and then finishes after all, one look is kept and one is charged.

The other gap was in the app. It made a new key for every attempt, so trying again after a timeout
paid twice if the first try had finished on the server. A second try now sends the same key
(`GenerationsStore.retry`).

Two *different* looks at once were a gap of their own. The counters were read, raised in Python and
written back, so looks that finished together counted as one, and somebody with one try left could
start several. A look that is still being made now counts as used, and a counter is written only if
nobody else wrote in between.

`api/tests/test_generate_idempotency.py` and `api/tests/test_counting.py` have these cases. One is
pinned as still not covered: two requests without a key are two looks.

**The store-level guard was kept, not deleted.** It is now the first line rather than the only
line.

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
was real, and they were about two different objects, for six weeks.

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

**The last one.** The Profile avatar was in the list above, and only half of it was converted. It
painted on the stripped key and pinned the full signed URL, token included, until this was read
again on 2026-12-25. Both now take the key from one function, and `pin()` requires it
(`app/lib/app/ui/pinned_image.dart`), so a caller that leaves it out does not compile.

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
instanced static `.ttf` files**, each registered with an explicit `weight:`, and the three
italics with `style: italic`.

**What changed.** One static file per weight, so there is nothing left to interpolate. The
helper still passes `FontVariation('wght', …)` (`tokens.dart:184`); against an instanced face
that is a no-op, and it was never removed. `f359898` is the commit that both added that
machinery and shipped the static files, which is why its subject line still reads "VF font wght
fix" next to this finding's "abandon variable fonts entirely". The fix also had to be applied
site by site as each one was spotted, and no systemic guard was added afterward.

**Lesson.** Stop fighting a platform text engine with workarounds. Remove the interpolation
step instead of correcting for it.

---

## F4 · An idempotency guard has to outlive the user row it points at

**2026-05-24** · payments, purchase path · caught before it shipped

**What was believed.** Account deletion and purchase deduplication are independent features.
Deleting a user should cascade their rows away; that is what the cascade is for.

**What was found.** The uniqueness constraint on `credit_pack_purchases.rc_transaction_id`
**is** the idempotency guard for credit grants. `grant_user_credits()` inserts with
`on conflict (rc_transaction_id) do nothing`, so a replayed purchase grants nothing.
Deleting an account, which Apple requires (Guideline 5.1.1(v)), would have cascade-deleted those
rows. With the row gone, the same transaction id no longer conflicts, the insert succeeds, and
the full pack is granted again. Delete the account, replay the purchase, get free credits,
repeatably.

Both halves were individually reasonable. The exploit only exists in their combination.

**How it was found.** While writing the deletion endpoint, by following what each path does to
the same table. The endpoint and the fix are the same commit (`5ab1bee`), so the hole never
shipped.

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

**What was found.** In sandbox testing, an account that had just subscribed stayed locked out, and it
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
been renamed. And the V2 response parser was written against a **guessed schema**: it read
field names that do not exist in RevenueCat's live response, so everything parsed as `None`
while reporting success.

**What ended it.** `fc8b3cb` rewrote the parser against the schema **verified by dumping the raw
JSON out of Cloud Run production logs**, with epoch-millisecond normalization and
duration-bucket period inference. Then `b90b591` made the backend's cached reason authoritative:
on divergence, invalidate the RevenueCat SDK cache and refetch both sides in parallel, instead of
trusting whichever cache answered first.

**Evidence.** Seventeen commits over three days, `1156086` through `b90b591`, fifteen of
them on the subscription path, one of which (`804fdf7`) puts back what the one before it changed.

**Lesson.** Never guess a third-party response schema and never hardcode a mutable dashboard
string. Dump the raw payload from production and parse against what the API actually returns.

---

## F2 · The migration was recorded as applied, and its ALTER had never run

**2026-05-11** · migrations · one collision, one retry

**What was believed.** A row in `schema_migrations` means that migration ran.

**What was found.** `users.free_credits` was still there after a migration that drops it had been
recorded as applied. Nothing errored, and every new row kept getting the base schema's
default of 3 (`20260423000001_base_schema.sql:19`).

**Why it happened.** One commit (`d9c666d`, 16:57) added two migration files carrying the same
14-digit version: `20260511000002_add_template_application_steps.sql` and
`20260511000002_drop_users_free_credits.sql`. Supabase keys `schema_migrations` by that version,
not by filename, so a single row claimed the slot for both files and only one of the two `ALTER`s
ran. The `drop column` on `users` was the one that did not; the retry migration's own header says
so.

**What changed.** Four hours later (`196ae3f`, 21:18) the duplicate file was deleted and
`20260512000001_drop_users_free_credits_retry.sql` shipped the same DDL as `drop column if
exists`, idempotently, rather than hand-correcting the bookkeeping to match reality. Its filename
says 05-12; both commits landed on 05-11.

**Lesson.** Never hand-edit migration bookkeeping. Ship a fresh idempotent migration, because
the bookkeeping is a claim about the schema and the schema is the only thing that can settle it.
The collision that made it possible is the cheap half to prevent, and that is what the
`migrations` gate refuses now: two files in one slot. Its label says what it still cannot do,
which is see whether a migration actually ran.

---

## F1 · A dev bypass flag shipped to production and returned 200 the whole time

**2026-04-25 to 2026-05-14** · config and deploy · two windows, two different mechanisms

**What was believed.** `MOCK_AI` is a local development convenience. Production obviously calls
the real model.

**What was found, the first time.** `MOCK_AI=true` was baked into the `--set-env-vars` line of
the Cloud Run deploy step (`beb57be`, 2026-04-25) and went live on the production service.
**Every generation returned the caller's own selfie back.** `6c613bb` flipped it to false two
days later.

**What was found, the second time, by a different route.** `e0b0fe6` (2026-05-11) removed
`MOCK_AI` from the deploy line altogether and changed `--set-env-vars` to `--update-env-vars`.
That was deliberate: the comment it added says it is so that flags toggled by hand on the live
service survive the next push to main. Three days later, while dumping Cloud Run environment
variables during an unrelated subscription investigation, the flag was true in production again,
set by hand to save Gemini cost during sandbox testing.

**Who it reached.** Both windows closed before the earliest release build recorded here
(2026-05-24), so what this reached was sandbox and TestFlight testing, not paying users. That is
timing, not design.

**Why nothing caught it.** The service was healthy. Requests returned 200. Latency looked
better than usual, because no model was being called. There is no log line for "returned the
wrong thing successfully".

**What changed, and what did not.** `6c613bb` closed the first window. The second was recorded
as a manual pre-submission check and **not enforced in code or deploy config**. The real default lives in
`api/core/config.py:40` (`MOCK_AI: bool = False`), and `api/cloudbuild.yaml` still carries no value
for it, on purpose.

**Lesson, and the limit of the fix.** A wrong value that still returns 200 is invisible in logs,
so it cannot be caught by watching for errors. The `deploy` gate in
`tools/repo_checks.py` greps `api/cloudbuild.yaml` for a truthy `MOCK_AI`, which catches the
April shape exactly and cannot catch the May one: the value it would have to read lives in the
running Cloud Run service. **A repository check cannot verify state that is not in the
repository.** Closing the May shape needs a deploy-time or startup-time assertion, and there
isn't one.
