import 'statement_models.dart';
import 'statement_text.dart';

/// Freedom Bank card statement. The operation text is spread around the
/// line that carries the date, amount and type: part of it can sit above
/// that line and part below, and long texts continue across page breaks.
/// Operations are separated by blank lines.
class FreedomParser implements StatementParser {
  const FreedomParser();

  @override
  StatementBank get bank => StatementBank.freedom;

  static final _row = RegExp(
    r'^\s*(\d{2}\.\d{2}\.\d{4})\s+([+-]\d[\d,]*\.\d{2})\s*[^\s\d]{0,3}\s+([A-Z]{3})\s+'
    r'(Платеж по кредиту|\S+)(?:\s{2,}(\S.*?))?\s*$',
  );
  static final _tableHeader = RegExp(r'^\s*Дата\s+Сумма\s+Валюта\s+Операция\s+Детали');
  static final _pageFooter = RegExp(
    r'Подлинность справки|просканировав QR|check-receipt',
  );
  static final _summary = RegExp(
    r'^\s*(Платеж|Перевод|Покупка|Снятие|Пополнение)\s+([+-]?\d[\d,]*\.\d{2})\s*₸\s*$',
  );
  static final _account = RegExp(
    r'KZ[0-9A-Z]{18}\s+([A-Z]{3})\s+(\d[\d,]*\.\d{2})\s*[₸$]',
  );
  static final _period = RegExp(
    r'за период с (\d{2}\.\d{2}\.\d{4}) по (\d{2}\.\d{2}\.\d{4})',
  );
  static final _card = RegExp(r'Номер карты:\s*\*+(\d{4})');

  @override
  ParsedStatement parse(List<String> lines) {
    final summary = <String, int>{};
    final closing = <String, int>{};
    DateTime? from;
    DateTime? to;
    String? card;

    var start = lines.indexWhere(_tableHeader.hasMatch);
    if (start < 0) {
      throw const StatementParseException('No operations table in Freedom statement');
    }

    for (final line in lines.take(start)) {
      final s = _summary.firstMatch(line);
      if (s != null) {
        summary[s.group(1)!] = amountMinorOf(s.group(2)!);
      }
      final a = _account.firstMatch(line);
      if (a != null) {
        closing[a.group(1)!] = amountMinorOf(a.group(2)!);
      }
      final p = _period.firstMatch(line);
      if (p != null) {
        from = parseStatementDate(p.group(1)!);
        to = parseStatementDate(p.group(2)!);
      }
      final c = _card.firstMatch(line);
      if (c != null && card == null) {
        card = c.group(1);
      }
    }

    final blocks = _splitBlocks(lines.skip(start + 1));
    final rows = <ParsedRow>[];
    final pending = <String>[];
    _Draft? last;
    final drafts = <_Draft>[];

    for (final block in blocks) {
      var hasDate = false;
      _Draft? current;
      final pre = <String>[...pending];
      pending.clear();
      for (final line in block.lines) {
        final m = _row.firstMatch(line);
        if (m == null) {
          if (current == null) {
            pre.add(line);
          } else {
            current.post.add(line);
          }
          continue;
        }
        hasDate = true;
        current = _Draft(m, pre: List.of(pre));
        pre.clear();
        drafts.add(current);
      }
      if (!hasDate) {
        // Text without a date line: either the start of an operation whose
        // date line is on the next page, or the end of the previous one.
        if (block.pageBreakAfter || last == null) {
          pending.addAll(pre);
        } else {
          last.post.addAll(pre);
        }
        continue;
      }
      last = drafts.last;
    }

    for (final d in drafts) {
      final date = parseStatementDate(d.match.group(1)!);
      if (date == null) {
        continue;
      }
      final detail = d.match.group(5);
      final parts = [
        ...d.pre,
        if (detail != null) detail,
        ...d.post,
      ];
      rows.add(ParsedRow(
        date: date,
        amountMinor: amountMinorOf(d.match.group(2)!),
        currency: d.match.group(3)!,
        bankType: d.match.group(4)!,
        description: collapseSpaces(parts.join(' ')),
      ));
    }

    if (rows.isEmpty) {
      throw const StatementParseException('No operations found in Freedom statement');
    }

    // The summary at the top is in tenge; compare it with the KZT rows only.
    // In the "Перевод" total the bank counts money that came in from a currency
    // conversion with a minus sign. The operation itself stays an income.
    int inSummary(ParsedRow r) =>
        r.bankType == 'Перевод' && r.description.contains('Перевод валюты')
            ? -r.amountMinor.abs()
            : r.amountMinor;
    final checks = <ReconciliationCheck>[];
    for (final entry in summary.entries) {
      final actual = rows
          .where((r) => r.currency == 'KZT' && r.bankType == entry.key)
          .fold<int>(0, (s, r) => s + inSummary(r));
      checks.add(ReconciliationCheck(entry.key, entry.value, actual));
    }

    return ParsedStatement(
      bank: bank,
      rows: rows,
      checks: checks,
      accountHint: card == null ? null : 'freedom:$card',
      periodFrom: from,
      periodTo: to,
      closingByCurrency: closing,
    );
  }

  List<_Block> _splitBlocks(Iterable<String> body) {
    final blocks = <_Block>[];
    var current = _Block();

    void close() {
      if (current.lines.isNotEmpty) {
        blocks.add(current);
      }
      current = _Block();
    }

    for (final line in body) {
      if (_pageFooter.hasMatch(line) || _tableHeader.hasMatch(line)) {
        if (current.lines.isNotEmpty) {
          current.pageBreakAfter = true;
          close();
        } else if (blocks.isNotEmpty) {
          blocks.last.pageBreakAfter = true;
        }
        continue;
      }
      if (line.trim().isEmpty) {
        close();
        continue;
      }
      current.lines.add(line);
    }
    close();
    return blocks;
  }
}

class _Block {
  final List<String> lines = [];
  bool pageBreakAfter = false;
}

class _Draft {
  _Draft(this.match, {required this.pre});

  final RegExpMatch match;
  final List<String> pre;
  final List<String> post = [];
}
