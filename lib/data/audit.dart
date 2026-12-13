import 'dart:convert';

import 'db/app_database.dart';

/// Writes one audit record. Call it inside the same database transaction
/// as the change it describes.
Future<void> writeAudit(
  AppDatabase db,
  DateTime now,
  String entityType,
  String entityRef,
  String action,
  Map<String, Object?> details,
) {
  return db.into(db.auditLog).insert(
        AuditLogCompanion.insert(
          entityType: entityType,
          entityRef: entityRef,
          action: action,
          detailsJson: jsonEncode(details),
          createdAt: now,
        ),
      );
}
