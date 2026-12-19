/// Designation hierarchy helpers shared across Manager+ inverter auto-sync
/// and team-wide lead document visibility.
const List<String> kManagerAndAboveKeywords = [
  'super admin',
  'admin',
  'managing director',
  'director',
  'chief executive',
  'chief operating',
  'chief financial',
  'chief technical',
  'vice president',
  'president',
  'founder',
  'co-founder',
  'partner',
  'head',
  'general manager',
  'zonal manager',
  'regional manager',
  'area manager',
  'branch manager',
  'senior manager',
  'territory manager',
  'sales manager',
  'solar manager',
  'operations manager',
  'project manager',
  'service manager',
  'business manager',
  'manager',
  'lead',
];

const List<String> _kNonManagerSubstrings = [
  'executive',
  'bde',
  'bda',
  'intern',
  'trainee',
  'technician',
  'helper',
  'electrician',
  'installer',
  'telecaller',
  'promoter',
  'associate',
  'assistant',
  'operator',
  'driver',
];

String normalizeDesignation(String? raw) {
  return (raw ?? '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s/-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

bool isManagerOrAboveDesignation(String? designation) {
  final norm = normalizeDesignation(designation);
  if (norm.isEmpty) return false;
  // Exact short executive abbreviations
  const shortExec = {'md', 'ceo', 'coo', 'cfo', 'cto', 'vp', 'gm', 'avp', 'evp', 'svp', 'zsm', 'rsm', 'asm', 'bm'};
  final tokens = norm.split(RegExp(r'[\s/-]+'));
  if (tokens.any(shortExec.contains)) return true;

  for (final kw in kManagerAndAboveKeywords) {
    if (norm.contains(kw)) {
      if (kw == 'manager' && (norm.contains('assistant manager') || norm.contains('trainee manager'))) {
        return false;
      }
      if (kw == 'lead' && norm.contains('lead gen')) {
        return false;
      }
      return true;
    }
  }
  for (final excl in _kNonManagerSubstrings) {
    if (norm.contains(excl)) return false;
  }
  return false;
}

String getDesignationTierLabel(String? designation) {
  return isManagerOrAboveDesignation(designation) ? 'Manager & Above' : 'Field Team';
}
