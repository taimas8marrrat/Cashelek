import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';
import '../common/format.dart';
import '../common/widgets.dart';

String _stamp() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

Future<void> _shareText(String fileName, String content) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsString(content);
  await Share.shareXFiles([XFile(file.path)]);
}

Future<void> exportCsvAction(BuildContext context, WidgetRef ref) async {
  try {
    final csv = await ref.read(reportServiceProvider).exportCsv();
    await _shareText('finance_${_stamp()}.csv', csv);
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

Future<void> backupAction(BuildContext context, WidgetRef ref) async {
  try {
    final json = await ref.read(reportServiceProvider).exportBackup();
    await _shareText('finance_backup_${_stamp()}.json', json);
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

Future<void> restoreAction(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final picked = await FilePicker.platform.pickFiles(type: FileType.any);
  final path = picked?.files.single.path;
  if (path == null || !context.mounted) {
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
    final text = await File(path).readAsString();
    await ref.read(reportServiceProvider).restoreBackup(text);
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
