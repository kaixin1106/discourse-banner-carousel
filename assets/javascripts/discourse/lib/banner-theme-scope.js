import { currentThemeId } from "discourse/lib/theme-selector";

// Resolves the active interface theme id from the
// <meta name="discourse_theme_id"> tag rendered by core's application layout.
// Returns undefined when the tag is absent (for example, customization is
// disabled or the DOM is not a full app shell).
export function activeThemeId() {
  try {
    return currentThemeId();
  } catch {
    return undefined;
  }
}

// A banner with an empty (or missing) theme_ids list shows on every theme.
// A restricted banner only matches when its list contains the active theme;
// when the active theme cannot be determined, restricted banners stay hidden
// because "only in these themes" can never be confirmed.
export function matchesThemeScope(banner, themeId = activeThemeId()) {
  const ids = banner?.theme_ids;
  if (!Array.isArray(ids) || ids.length === 0) {
    return true;
  }
  if (themeId === undefined || themeId === null || themeId === "") {
    return false;
  }
  return ids.some((id) => Number(id) === Number(themeId));
}
