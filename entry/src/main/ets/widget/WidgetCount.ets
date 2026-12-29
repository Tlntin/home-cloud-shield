// Each counter shares half of a 2×2 card. Keep the unit visible even when
// rounding carries into the next group (e.g. 999,999 -> 1M).
export function widgetCount(value: number): string {
  if (!Number.isFinite(value) || value <= 0) return '0';
  if (value < 10000) return Math.floor(value).toString();
  const units = ['K', 'M', 'B', 'T'];
  let scaled = value / 1000;
  for (let i = 0; i < units.length; i++) {
    if (scaled < 999.5) {
      const digits = scaled < 99.95 ? 1 : 0;
      return Number(scaled.toFixed(digits)).toString() + units[i];
    }
    scaled /= 1000;
  }
  return '999T+';
}
