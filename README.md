# Cashelek

Учёт личных финансов для Казахстана. Данные хранятся только на вашем устройстве.
Языки: русский, қазақша, English.

## Установить

**Android:** [скачать Cashelek.apk](https://github.com/taimas8marrrat/Cashelek/releases/latest/download/Cashelek.apk),
открыть файл и разрешить установку из этого источника.

**iPhone:** открыть в Safari [веб-версию](https://taimas8marrrat.github.io/Cashelek/),
нажать «Поделиться», затем «На экран Домой».

## Важно знать

- Делайте резервную копию: «Ещё» → «Сохранить резервную копию». В веб-версии
  очистка данных сайта удаляет всё.
- Забытый PIN-код восстановить нельзя: остаётся только стереть данные и
  восстановить их из копии.
- В веб-версии нет входа по отпечатку и лицу, только PIN.

## Что умеет

- Счета в разных валютах, расходы, доходы, переводы, свои курсы валют
- Импорт PDF-выписок: Kaspi и Freedom (русский, казахский, английский), Halyk (русский)
- Автоучёт платежей из уведомлений Kaspi и Halyk (только Android)
- Бюджеты, цели, сроки платежей, отчёты, журнал изменений
- Экспорт в CSV, резервная копия, PIN-код

## Для разработчика

```
flutter create --platforms=android --org kz.cashelek --project-name cashelek .
python3 android_native/apply.py
cp -r branding/android-res/. android/app/src/main/res/
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter test
flutter run
```

- Пуш в `main` запускает проверки и публикует веб-версию в ветку `gh-pages`.
- APK: вкладка Actions, workflow `build`, кнопка «Run workflow».
- APK подписывается ключом из секретов `KEYSTORE_BASE64` и `KEYSTORE_PASSWORD`.
  Файл ключа нельзя добавлять в репозиторий.

## Приватность

- Настоящие выписки не коммитятся (`/statements/`, `/private/` в `.gitignore`).
- В тестах только вымышленные данные.
- ИИН, телефоны и номера счетов в базу не сохраняются.

## Переводы

Казахский текст (`lib/l10n/app_kk.arb`) написан ИИ, его стоит показать носителю языка.
