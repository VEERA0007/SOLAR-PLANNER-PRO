/// The PDF fonts built into the `pdf` package only cover basic Latin letters. This turns the
/// few typographic symbols we might type or paste into plain look-alikes, so nothing prints as a box.
String cleanText(String s) {
  const map = <String, String>{
    '•': '-', '‣': '-', '●': '-', '–': '-', '—': '-', '−': '-',
    '‘': "'", '’': "'", '“': '"', '”': '"', '×': 'x', '≥': '>=', '≤': '<=',
    '₹': 'Rs. ', '✓': '-', '✔': '-', '·': '|', '…': '...', ' ': ' ', '→': '->',
  };
  final b = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    final m = map[ch];
    if (m != null) {
      b.write(m);
    } else if (r == 10 || (r >= 32 && r <= 126) || (r >= 161 && r <= 255)) {
      b.write(ch);
    }
  }
  return b.toString();
}
