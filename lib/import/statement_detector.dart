import 'freedom_parser.dart';
import 'halyk_parser.dart';
import 'kaspi_parser.dart';
import 'statement_models.dart';

/// Recognizes the bank from the header of the statement (first 40 lines).
StatementBank? detectBank(List<String> lines) {
  final head = lines.take(40).join('\n').toLowerCase();
  // The bank code in the header is the same in every language.
  if (head.contains('ksnvkzka')) {
    return StatementBank.freedom;
  }
  if (head.contains('hsbkkzkx')) {
    return StatementBank.halyk;
  }
  if (head.contains('caspkzka')) {
    return StatementBank.kaspi;
  }
  if (head.contains('фридом') || head.contains('freedom') || head.contains('bankffin')) {
    return StatementBank.freedom;
  }
  if (head.contains('народный банк') || head.contains('halyk')) {
    return StatementBank.halyk;
  }
  if (head.contains('kaspi')) {
    return StatementBank.kaspi;
  }
  return null;
}

StatementParser parserFor(StatementBank bank) => switch (bank) {
      StatementBank.kaspi => const KaspiParser(),
      StatementBank.halyk => const HalykParser(),
      StatementBank.freedom => const FreedomParser(),
    };

/// Detects the bank and parses. Pass [bank] to override detection.
ParsedStatement parseStatement(List<String> lines, {StatementBank? bank}) {
  final detected = bank ?? detectBank(lines);
  if (detected == null) {
    throw const StatementParseException('Bank not recognized');
  }
  return parserFor(detected).parse(lines);
}
