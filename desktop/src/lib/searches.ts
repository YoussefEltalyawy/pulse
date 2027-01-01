const KEY = "pulse_searches";

export function recentSearches(): string[] {
  try {
    const list = JSON.parse(localStorage.getItem(KEY) ?? "[]");
    return Array.isArray(list) ? list : [];
  } catch {
    return [];
  }
}
/** Remembers a search once something was opened or played from it, not every half-typed word. */
export function rememberSearch(q: string) {
  const text = q.trim();
  if (text) localStorage.setItem(KEY, JSON.stringify([text, ...recentSearches().filter((x) => x.toLowerCase() !== text.toLowerCase())].slice(0, 20)));
}
export function forgetSearch(q: string): string[] {
  const left = recentSearches().filter((x) => x !== q);
  localStorage.setItem(KEY, JSON.stringify(left));
  return left;
}
