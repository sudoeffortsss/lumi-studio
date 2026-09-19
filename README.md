# Lumi Studio

AI makeup try-on for iOS. Live on the App Store and still in use.

Flutter app, FastAPI backend on Cloud Run, Supabase Postgres. Built and operated
by one person.

## Run it

```bash
# App
flutter pub get
flutter run -d "iPhone 17 Pro"

# Backend, in a second terminal
python3 -m venv .venv
.venv/bin/pip install -r api/requirements.lock.txt
.venv/bin/uvicorn api.main:app --port 8000 --reload
```

Pointing the app at a local backend needs `--dart-define=API_BASE_URL=...`;
the default in `lib/app/data/env.dart` points at Cloud Run.

## Verify it

```bash
make check     # 6 repository checks, the analyzer, 15 Dart tests, 10 api tests
make help      # everything else
```

Four of those six checks exist because this project already shipped that class of
defect. The other two say so themselves when you run them: `secrets` is labelled
preventive, and `migrations` only checks that every migration filename carries a
unique stamp, not whether one actually ran. Each was deliberately broken once and
observed to fail before it was committed.

## Layout

```text
lib/          Flutter app
api/          FastAPI backend, and its tests
supabase/     schema; 26 migrations applied in filename date order
tools/        offline pipelines, never shipped inside the app
docs/         icon artwork
```

## Going deeper

- **[FINDINGS.md](FINDINGS.md)** records the eleven times an assumption about this
  repository turned out to be wrong, with the commits. Start at F6 if you only
  read one: eleven attempts, five recurrences, six weeks.

## A note on this file

It used to be a 25KB architecture document, and it was four months out of date:
it named a model version that had been replaced, a font package that had been
removed, and three of the twenty-six migrations. That was not a discipline
problem. A README is a place with no mechanism forcing it to keep up, so
anything that changes will rot there. What changes now lives in FINDINGS.md, which
only ever grows. What is left here is meant to still be true in six months.
