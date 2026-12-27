# Lumi Studio

Lumi Studio is an iOS app that shows a makeup look on your own selfie, for anyone who wants to see a look on their face before trying it.

![Four screens: the gallery, the camera, the finished look, and the same face before](docs/images/demo.jpg)

**[Open the demo in your browser](https://sudoeffortsss.github.io/lumi-studio/)**. It is the Flutter code in this repository, running on sample data. The faces are AI-generated. The app was on the App Store until September 30, 2026. When the service behind it stopped, its database held 912 looks from 337 accounts.

To run the same demo on your machine, at http://localhost:8080, you need Flutter 3.41.6 or newer:

```bash
brew install --cask flutter
make demo
```

I started in January 2026, in another repository. People who tried that version said it was hard to use, so in late April I started again, from the interface, and the history here begins there. The app closed at the end of September. The commits from December came later: I read the code again, fixed what I found, and got it ready to publish.

## What went wrong

Five problems from building and running the app, and what the code does now. The month says when each was fixed. The service had stopped by December, so those fixes never ran in production. The app had no paying customers, so the purchase code was only ever exercised with test purchases.

- **A retry could charge twice** (June, the rest in December). Now two copies of one request make one look, even at the same moment, and the user is charged only after it is saved. Code: [`generation_requests.py`](api/services/generation_requests.py), [`generate.py`](api/routes/generate.py). Story: [F7](docs/findings.md#f7--client-side-debounce-is-not-idempotency).
- **The app's word was enough to get credits** (December). Now they are added only when RevenueCat lists the purchase, once for each, and the database refuses everyone but the backend. Code: [`credit_manager.py`](api/services/credit_manager.py). Story: [F12](docs/findings.md#f12--the-apps-own-key-could-hand-out-credits), [F4](docs/findings.md#f4--an-idempotency-guard-has-to-outlive-the-user-row-it-points-at).
- **Opening the app offline could cost you your account** (December). There is no password, so a lost session is a lost account. Now a new one is made only when the server refuses the old one. Code: [`sign_in.dart`](app/lib/app/services/sign_in.dart). Story: [F13](docs/findings.md#f13--being-offline-was-taken-for-being-signed-out).
- **Four systems disagreed about who had subscribed** (May, the rest in December): Apple, RevenueCat, the backend, and the app. Now, when the backend says "pay" and the app still says "subscribed", the app drops its copy and both ask RevenueCat again. Code: [`entitlement_store.dart`](app/lib/app/state/entitlement_store.dart), [`subscription_manager.py`](api/services/subscription_manager.py). Story: [F3](docs/findings.md#f3--four-independent-breaks-behind-one-screen-and-the-fix-was-to-stop-guessing).
- **Photos flashed white for six weeks** (June, the profile photo in December). There were several causes. The last one came with a fix and stayed for 16 days: the code kept one copy of a photo in memory and drew a different one. Now both are the same object. Code: [`user_photo.dart`](app/lib/app/ui/user_photo.dart). Story: [F6](docs/findings.md#f6--an-image-pin-protects-the-exact-cache-key-that-is-painted-and-it-was-not-the-one-being-painted).

## How a try-on works

1. The phone checks that the photo has a face in it, then uploads it to private storage.
2. `POST /api/generate` checks how many looks the user has left, then sends the photo and the look's prompt to Gemini 3.1 Flash Image.
3. The result goes to private storage, and the app gets a link to it that expires.
4. The user is charged one look only after the result exists.

## Many looks at once

The model takes 10 to 30 seconds for a look, and each look kept a server thread busy for all of that time. All endpoints shared 40 threads, so with 40 looks being made, every other request had to wait until one was finished. Looks now have 80 threads of their own, as many as the requests that Cloud Run sends to one server at a time.

In a load test with 60 looks at once, the request that the app's first screen waits for took a median of 11.75 seconds before and 0.08 after. A phone that knows its user waits three seconds at most, and then opens with what it has saved. That is five runs each (11.70 to 12.15, and 0.07 to 0.08) on one laptop with 12 cores and a load average of 4 to 5. The model, which takes 15 seconds, the database, at 0.03 seconds a question, and the storage were stand-ins. The change never ran in production. `make load-test` repeats the test. Code: [`generate.py`](api/routes/generate.py), [`load_test.py`](tools/load_test.py).

## Where it ended

The service stopped on September 29, 2026. The first three numbers are from that day, the survey from the day before. Accounts are anonymous, and one phone could end up with more than one, so they are not a count of people. Accounts that were deleted are not in it. The survey paid ten free looks and said to skip a question about something that went well, so the last two rows are about those who had a problem to report, not about everybody.

| What | Count |
| --- | --- |
| Accounts that made a look | 337 |
| Countries they are in, by the phone's region setting, for the 288 that have one | 29 |
| Looks in the database | 912 |
| Accounts that answered "What did not work about your finished look?" | 59 |
| Of those, picked "It did not look like me", one of four answers. More than one could be picked | 31 |

That last number is the problem the app did not solve. The survey that found it is in [`feedback_survey_screen.dart`](app/lib/app/screens/feedback_survey_screen.dart).

## What is in here

| Folder | What it is |
| --- | --- |
| [`app/`](app/) | The Flutter app. The demo is `lib/main_demo.dart` and `lib/demo/`. |
| [`api/`](api/) | The FastAPI backend, built for Cloud Run: 28 endpoints, one file per area in `routes/`. |
| [`supabase/`](supabase/) | The Postgres schema, as 33 migrations. The ones dated December 2026 never ran in production. |
| [`docs/findings.md`](docs/findings.md) | 14 times an assumption turned out to be wrong, with the commits. |
| [`tools/`](tools/) | Repository checks, the load test, and the color matcher that paired looks with products. |

The history was cleaned before publishing. Private notes, account ids, and all prompts but one are gone, so an old commit can mention something that is not here. The messages of 51 of the 153 commits from before December were edited, because they were garbled, private, or wrong. Authors and dates are unchanged.

## Test it

`make check` runs 7 repository checks, the Flutter analyzer, 86 Dart tests, and 119 API tests. The API tests cover repeated and overlapping generate requests, credit purchases, the subscription sync, and account deletion.

`make test-db` needs a Postgres. It builds the database from its migrations and tries 76 rules, such as who may read which table. Then 40 accounts claim the same reward 20 times each, over 20 connections at once: 40 rewards, every time. Without the locks the same test has to fail, and it does. CI is set up to run all of this on every push.

To run the backend you need your own Supabase, Gemini, and RevenueCat accounts. [`api/.env.example`](api/.env.example) lists the keys. Supabase needs the migrations, anonymous sign-in turned on, two private storage buckets, `user_uploads` and `generations`, and a public one, `templates`. The database starts empty. The app brings its own copy of the looks and the persona texts. The prompts are not included, except [one as a sample](api/admin_tools/sample_prompt.txt).

## License

Copyright 2026 Thunder Matrix, Inc. All rights reserved. You may read this code and run it on your own computer. You may not use, copy, change, or redistribute it, or present it as your own work. See [LICENSE](LICENSE).
