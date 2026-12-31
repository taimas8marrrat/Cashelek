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
- Database (Drift, schema v6), audit log written in the same transaction as each change, soft delete.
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

## Balances and statements
- A correction (`isAdjustment`) means "the bank showed this balance now". When an import or its undo adds or removes operations dated up to the last correction, `ImportService._keepBalance` adds one more correcting row, so the confirmed balance does not move. Rows have only a date: a purchase made on the day of the correction but after it is treated as already included.
- Cash withdrawals are saved with `meaning = own` (balance changes, spending does not). For cash deposits and moves between cards without a name the import preview asks; the default is "counts". The same switch is in the operation form.
- "Total balance" = own + shared accounts; accounts of other people are left out. Month totals still include operations of every account.
- Learned rules match whole words (`ruleFits`); a rule for a person ("Имя Ф.") fits only that person.

## The conclusion on the home screen
- `lib/data/outlook.dart` is pure: `computeOutlook` gives one state and its numbers, `pickIdea` gives one idea. All thresholds are starting values, not validated on users.
- Free = counted accounts - planned payments - goal money lying on them - what goals still need. Income that has not come is never counted. The period ends the day before the next income date the user has set, otherwise in 30 days; never at the end of the month.
- When something decisive is unknown the state is `unknown` and the card asks for that one thing. Without an income date there are no "spend less" warnings.
- The wording never says "you can spend up to X" (it works as a target) and never judges help to people, health, food or study.
- `lib/data/transfer_people.dart`: a recipient is recognised from the note at read time (`personKey`), only the key and the meaning are stored. Operations marked "own" are left out of spending in Home, Reports, Budgets and Recap by `TransferPeople.isOwn`; use it in any new total. A loan is written on operations, never as a habit.
- A paid deadline is linked to its expense (`Transactions.deadlineId`), so that a bill is not counted twice.
- Known limits: a deposit to a goal kept outside the app lowers the plan at once, and the free sum looks higher until the outgoing payment is recorded. Halyk and Freedom statements do not name the recipient. Kazakh texts need a native check.

## Payments from bank notifications (Android only)
- `android_native/`: Kotlin code and the manifest patch, put into the generated `android/` by `apply.py` (CI does it). The listener keeps only messages about money from the chosen banks in a private queue and drops texts with codes; the reminder is one inexact daily alarm.
- `lib/capture/`: `capture_banks.dart` has one parser per bank, written from real texts; to add a bank or a form, add a parser and a test. `CaptureService` records, removes repeats and builds the "to check" list. `CaptureController.sync` runs on start and on return to the app: operations appear when the app is opened, not at the moment of payment.
- The amount and the direction are always recorded; only the category may wait for the user. Unknown texts are shown and never recorded by guess.
- Captured rows have no import hash, so a statement import treats them like hand-made ones and does not double them. When an import is undone, its rows that a notification had also reported stay as captured ones.
- The same text without a balance within 2 minutes is recorded and waits in "to check" marked as a possible repeat.

## Text on the screens
- Names and sums are semibold, captions are medium 14 (`HintText`, list subtitles), never thinner or smaller. The scale is in `app_theme.dart`; do not set sizes in screens.
- A caption says only what the name, the sum or the picture does not. Long explanations go under `MoreInfo`; warnings about money and data stay visible.
- Sums on screens use `formatShort` (no ",00"). Rows with a sum use `SumTile`, which moves the sum under the name when the system text is large.

## Build and test
- CI: `.github/workflows/build-apk.yml`. Job `check` runs build_runner, `flutter analyze --no-fatal-infos` (warnings are fatal), `flutter test`. Job `apk` runs on tags `v*` or manual dispatch and uploads the APK artifact and publishes `Cashelek.apk` as a release. On pull requests it only uploads the artifact.
- Locally: `flutter pub get && dart run build_runner build --delete-conflicting-outputs && flutter test`.
- `*.g.dart` and `lib/l10n/gen/` are generated and ignored by git.

## Privacy rules for samples
`test/fixtures/*.txt` are synthetic statement texts with invented amounts, dates and merchants. Never commit real statements (names, IIN, account numbers, phones). `/statements/` and `/private/` are git-ignored.
