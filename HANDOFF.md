# Handoff: personal finance app (Flutter, Android)

Owner: Taimas (Kazakhstan). Languages of the app: Kazakh, Russian, English.
All data stays on the phone. The owner writes in Russian and prefers short,
correct answers, no emoji.

## State: about 80% of version 1.0

Logic and screens are written and covered by 80+ automated tests (CI is
green). What is NOT done is listed below. Nothing has been run on a real
phone yet: no Flutter SDK was available where the code was written, so
every check came from GitHub Actions.

### Done
- Database (Drift, schema v3), audit log written in the same transaction as each change, soft delete.
- Accounts (several banks, currencies, owner label), operations, transfers (two linked rows), categories (16 built in + own).
- Statement import for Kaspi, Halyk, Freedom: parsers, reconciliation with the totals printed in the statement, duplicate protection, category rules (built in + personal, learned from the user's choices), batch undo, linking pairs of operations into transfers between own accounts.
- PDF reading: `lib/import/pdf_text_extractor.dart` (pdfrx) rebuilds layout-like text lines; the rebuild rule was checked locally against real statements, which are not in the repo.
- Budgets (monthly limit per expense category), savings goals, deadlines (monthly repeat), manual exchange rates, month reports, balance reconciliation with a correcting entry.
- Export: CSV; full JSON backup and restore.
- Localization ru/kk/en (180 strings), generated from ARB files in `lib/l10n`.

### Design (chosen: variant A, "calm bank"; name "Cashelek")
- Done: theme tokens for light and dark (`app_theme.dart`, `AppColors`), Golos Text, logo and launcher icon (`branding/`, copied into `android/` by CI), operations list, operation form, statement import.
- Done (batch B): home, accounts list and detail, settings, overdue badge on Plans.
- Next: goals, deadlines, budgets (C), reports, audit, empty states (D).
- Decided with the owner: design existing functions first; missing features from the brief (PIN, notifications, CSV/Excel import, XLSX, charts, search, rules screen) come later.

### Not done (in priority order)
1. Run on a real device and fix what breaks. Highest risk: PDF text extraction (`PdfrxTextExtractor`), because it cannot be tested in CI. If `fullText` and `charRects` lengths differ on some PDFs, fix `extractLines`. Constants in `rebuildLayoutLines` (`wordGap`, `columnGap`, `blockFactor`) may need tuning.
2. Visual design: apply the designer's tokens, logo and icon (see `docs/design-brief-ТЗ-дизайнера.docx`). Colors and typography live only in `lib/core/theme/app_theme.dart`.
3. Release build: signing key, `android/` folder is generated in CI by `flutter create`; commit it once the icon and signing are set. Today the APK is signed with the debug key.
4. Kazakh texts need a native speaker check.
5. Small gaps: edit/rename an account, edit a category, delete a person, reconcile screen for all accounts at once, search in operations, dark theme review.
6. Version 1.1 ideas: paste SMS text, recurring operations, CSV/Excel import with column mapping (parsers take `List<String>` so new banks are easy: add a parser, register it in `statement_detector.dart`, add rules in `import_rules.dart`).

## Architecture
- `lib/data/` services: `LedgerService` (accounts, operations, transfers, audit), `PlanningService` (budgets, goals, deadlines, rates), `ReportService` (summaries, reconciliation, CSV, backup), `lib/import/ImportService`.
- Money is an integer in minor units (`Money`). Never use double for amounts.
- Business rule violations are `LedgerException(code)`; `errorMessage()` maps codes to localized text.
- UI reads through Riverpod providers in `lib/data/queries.dart`; after any write call `ref.bump()` to reload.
- Screens: `lib/features/*`. Detail screens are pushed on the root navigator so the bottom bar hides.

## Build and test
- CI: `.github/workflows/build-apk.yml`. Job `check` runs build_runner, `flutter analyze --no-fatal-infos` (warnings are fatal), `flutter test`. Job `apk` runs on tags `v*` or manual dispatch and uploads the APK artifact and publishes `Cashelek.apk` as a release.
- Locally: `flutter pub get && dart run build_runner build --delete-conflicting-outputs && flutter test`.
- `*.g.dart` and `lib/l10n/gen/` are generated and ignored by git.

## Privacy rules for samples
`test/fixtures/*.txt` are synthetic statement texts with invented amounts, dates and merchants. Never commit real statements (names, IIN, account numbers, phones). `/statements/` and `/private/` are git-ignored.
