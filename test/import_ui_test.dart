import 'dart:io';

import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/providers.dart';
import 'package:cashelek/features/import/import_screen.dart';
import 'package:cashelek/features/operations/operation_form_screen.dart';
import 'package:cashelek/import/pdf_text_extractor.dart';
import 'package:cashelek/l10n/gen/app_localizations.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/core/theme/app_theme.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Picker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({String? dialogTitle, String? initialDirectory, FileType type = FileType.any, List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading, @Deprecated( 'allowCompression is deprecated and has no effect. Use compressionQuality instead.') bool allowCompression = false, int compressionQuality = 0, bool allowMultiple = false, bool withData = false, bool withReadStream = false, bool lockParentWindow = false, bool readSequential = false,}) async =>
      FilePickerResult([PlatformFile(name: 's.pdf', size: 1, bytes: Uint8List(1))]);

  @override
  Future<bool?> clearTemporaryFiles() async => true;
}

class _Extractor implements PdfTextExtractor {
  @override
  Future<List<String>> extractLines(Uint8List bytes) async =>
      File('test/fixtures/halyk.txt').readAsLinesSync();
}

void main() {
  // The real font, so that the sizes in the test match the phone.
  setUpAll(() async {
    final loader = FontLoader('GolosText');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(File('assets/fonts/GolosText-$weight.ttf')
          .readAsBytes()
          .then((b) => ByteData.view(b.buffer)));
    }
    await loader.load();
  });

  for (final language in ['ru', 'kk', 'en']) {
    testWidgets('own money is asked in the import, large text: $language',
        (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      FilePicker.platform = _Picker();
      final db = AppDatabase(NativeDatabase.memory());
      final ledger = LedgerService(db);
      await ledger.createAccount(name: 'Halyk', opening: const Money(100000000), bankKey: 'halyk');
      late AppLocalizations l10n;
      Widget app(Widget home) => ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) => db),
              pdfTextExtractorProvider.overrideWithValue(_Extractor()),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              locale: Locale(language),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(builder: (context) {
                l10n = AppLocalizations.of(context);
                return home;
              }),
            ),
          );
      await tester.pumpWidget(app(const ImportScreen()));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text(l10n.importPick));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text(l10n.opOwnMoney), findsWidgets);
      final all = find.text(l10n.importAllOwnHint);
      expect(all, findsOneWidget);
      await tester.tap(all);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byType(FilledButton).last);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      final own = (await ledger.listTransactions())
          .where((t) => t.meaning == TransferMeaning.own)
          .toList();
      expect(own.length, greaterThan(1));

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(OperationFormScreen(transaction: own.first)));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
      expect(find.text(l10n.opCategory), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await db.close();
    });
  }
}
