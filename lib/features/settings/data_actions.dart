import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';
import '../insights/insight_state.dart';

String _stamp() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

Future<void> _shareText(String fileName, String content) async {
  if (kIsWeb) {
    // No file system in the browser: it shares or downloads the bytes.
    await Share.shareXFiles(
      [XFile.fromData(utf8.encode(content), mimeType: 'text/plain')],
      fileNameOverrides: [fileName],
    );
    return;
  }
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsString(content);
  try {
    await Share.shareXFiles([XFile(file.path)]);
  } finally {
    // Exported data must not stay in the cache.
    if (await file.exists()) {
      await file.delete();
    }
  }
}

Future<void> exportCsvAction(BuildContext context, WidgetRef ref) async {
  try {
    final l10n = AppLocalizations.of(context);
    final csv = await ref
        .read(reportServiceProvider)
        .exportCsv(categoryName: (c) => categoryTitle(l10n, c));
    // The mark at the start tells Excel the file is UTF-8.
    await _shareText('cashelek_${_stamp()}.csv', '\uFEFF$csv');
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

Future<void> backupAction(BuildContext context, WidgetRef ref) async {
  try {
    final json = await ref.read(reportServiceProvider).exportBackup();
    await _shareText('cashelek_backup_${_stamp()}.json', json);
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

Future<void> restoreAction(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final picked = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
  final bytes = picked?.files.single.bytes;
  // The picker keeps a copy of the backup in the app cache.
  try {
    await FilePicker.platform.clearTemporaryFiles();
  } catch (_) {}
  if (bytes == null || !context.mounted) {
    return;
  }
  final ok = await confirm(
    context,
    l10n.settingsRestoreConfirm,
    l10n.actionContinue,
    l10n.actionCancel,
  );
  if (!ok) {
    return;
  }
  try {
    final text = utf8.decode(bytes, allowMalformed: true);
    await ref.read(reportServiceProvider).restoreBackup(text);
    await ref.read(insightAnswersProvider.notifier).clear();
    ref.bump();
    if (context.mounted) {
      showMessage(context, l10n.settingsRestored);
    }
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}
