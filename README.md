# cashelek

Personal finance tracker for Android. All data stays on the phone.
Languages: Kazakh, Russian, English. Working name: "Финансы".

Status: stage 1 (skeleton). See the implementation plan for stages 2-8.

## What is in stage 1

- Material 3 app shell with five tabs (Home, Operations, Accounts, Budgets, Settings)
- go_router with a stateful bottom navigation
- Riverpod settings (language, theme) saved on the device
- Localization (ARB files for kk, ru, en; plural forms)
- Money type in tiyn plus a parser for bank amount formats (Kaspi, Halyk, Freedom)
- GitHub Actions: analyze, tests, APK build on a `v*` tag or manual run

## Run locally

```
flutter create --platforms=android --org kz.cashelek --project-name cashelek .
flutter pub get
flutter test
flutter run
```

`flutter create .` only adds the missing `android/` folder and does not overwrite `lib/`.

## Get an APK from GitHub

1. Push the repository to GitHub.
2. Run the `build` workflow manually in the Actions tab, or push a tag `v*`.
3. Open the Actions tab, wait for the `build` workflow, then download `Cashelek.apk`
   from the Releases page (Android only).

The stage 1 APK is signed with the debug key. Release signing is added in stage 7.

## Privacy rules

- Real bank statements are never committed. `.gitignore` blocks `/statements/`, `/private/`.
- Tests use only anonymized fixtures in `test/fixtures/`.
- IIN, phone numbers and account numbers are not stored in the database.

## Translations

Kazakh strings in `lib/l10n/app_kk.arb` were written by an AI and should be checked
by a native speaker before release.
