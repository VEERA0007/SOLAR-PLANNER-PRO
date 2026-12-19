/**
 * Shared designation hierarchy helpers for Solar Planner.
 * Manager and above roles receive automatic fleet-wide inverter background sync
 * and team-level visibility across leads & documents.
 */

export const MANAGER_AND_ABOVE_KEYWORDS = [
  'md',
  'managing director',
  'ceo',
  'chief executive',
  'coo',
  'cfo',
  'cto',
  'vp',
  'vice president',
  'director',
  'general manager',
  'gm',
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
  'manager',
  'head',
  'admin',
  'super admin',
] as const;

export function normalizeDesignation(raw?: string | null): string {
  return String(raw || '')
    .trim()
    .toLowerCase()
    .replace(/\s+/g, ' ');
}

export function isManagerOrAboveDesignation(designation?: string | null): boolean {
  const norm = normalizeDesignation(designation);
  if (!norm) return false;
  // Exact short abbreviations
  if (norm === 'md' || norm === 'ceo' || norm === 'vp' || norm === 'gm' || norm === 'coo' || norm === 'cfo' || norm === 'cto') {
    return true;
  }
  // Explicitly exclude junior non-manager roles that happen to not match manager
  if (/\b(bde|executive|intern|trainee|technician|helper|assistant)\b/.test(norm) && !/\b(manager|director|head|vp|president|admin)\b/.test(norm)) {
    return false;
  }
  return /\b(md|managing director|ceo|chief executive|vp|vice president|director|general manager|gm|manager|head|admin|super admin)\b/.test(
    norm
  );
}

export function getDesignationTierLabel(designation?: string | null): string {
  const norm = normalizeDesignation(designation);
  if (/\b(md|managing director|ceo|chief executive|vp|vice president|director)\b/.test(norm)) {
    return 'Leadership';
  }
  if (isManagerOrAboveDesignation(norm)) {
    return 'Manager+';
  }
  return 'Executive';
}
