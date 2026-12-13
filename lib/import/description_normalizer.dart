/// Turns a bank description into a stable key for matching rules and for
/// building the duplicate hash.
///
/// Steps: unify Kazakh letters (Kaspi prints the Latin schwa "ə" instead of
/// "ә"), upper case, drop bank phrases, shop codes and long digit runs,
/// drop city and country tails and legal forms ("IP", "TOO"), tidy spaces.
String normalizeDescription(String raw) {
  var s = raw.replaceAll('ə', 'ә').replaceAll('Ə', 'Ә').toUpperCase();

  s = s.replaceAll(RegExp(r'NUR-\s*SULTAN'), 'NUR-SULTAN');
  s = s.replaceFirst(
    RegExp(r'^\s*(ОПЕРАЦИЯ ОПЛАТЫ У КОММЕРСАНТА|ОПЛАТА У КОММЕРСАНТА)\s*'),
    '',
  );
  s = s.replaceAll(RegExp(r'\.?KASSA-?\s*\d*\.?'), ' ');
  s = s.replaceAll(RegExp(r'\.NSF\d+'), ' ');
  s = s.replaceAll(RegExp(r'\d{6,}'), ' ');
  s = s.replaceAll(RegExp(r'[«»"]'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

  final tail = RegExp(
    r'(?:^|\s)(?:KZ|Q\.|G\.ASTANA|G\.ALMATY|ASTANA|ALMATY|NUR-SULTAN|KARAGANDA|'
    r'TARAZ|SHYMKENT|AKTAU|ATYRAU|AKTOBE|PAVLODAR)$',
  );
  while (true) {
    final next = s.replaceFirst(tail, '').trim();
    if (next == s || next.isEmpty) {
      break;
    }
    s = next;
  }

  s = s.replaceFirst(RegExp(r'^(?:IP|ИП|TOO|ТОО|AO|АО)\s+'), '');
  s = s.replaceAll(RegExp(r'[.,;:]+$'), '').trim();
  return s.replaceAll(RegExp(r'\s+'), ' ');
}

/// Readable title for the preview: normalized text in "Title Case".
String displayTitle(String raw) {
  final key = normalizeDescription(raw);
  if (key.isEmpty) {
    return raw.trim();
  }
  return key.split(' ').map(_capitalize).join(' ');
}

String _capitalize(String word) {
  if (word.isEmpty) {
    return word;
  }
  final lower = word.toLowerCase();
  return lower[0].toUpperCase() + lower.substring(1);
}
