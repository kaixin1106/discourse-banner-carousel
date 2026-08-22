import { ajax } from "discourse/lib/ajax";
import { matchesThemeScope } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-theme-scope";

// Only images that can actually be shown are warmed during boot: scoped to
// the entry route (guessed from the URL, refined later by the carousel) and
// to the device's <picture> variant, so a desktop visitor no longer downloads
// mobile images for banners it will never display. The first visible slide is
// fetched at high priority; remaining slides warm one-by-one during browser
// idle time so they never compete with critical boot resources. Everything
// still fails open: a slow or broken preload only costs lazy loads later.
export const PRELOAD_ENDPOINT = "/banner-carousel/banners.json";
// Keep in sync with the media query on <source> in banner-carousel-slide.gjs.
export const MOBILE_MEDIA_QUERY = "(max-width: 47.999rem)";

let cachedBanners = null;
let preloadPromise = null;
let preloadListPromise = null;

function preloadImage(url, { priority } = {}) {
  return new Promise((resolve) => {
    if (typeof Image === "undefined") {
      resolve();
      return;
    }

    const image = new Image();
    if (priority && "fetchPriority" in image) {
      image.fetchPriority = priority;
    }
    const done = () => {
      image.onload = null;
      image.onerror = null;
      resolve();
    };
    image.onload = done;
    image.onerror = done;
    image.src = url;
  });
}

function nextIdleTick() {
  return new Promise((resolve) => {
    if (typeof window === "undefined") {
      resolve();
    } else if (typeof window.requestIdleCallback === "function") {
      window.requestIdleCallback(() => resolve());
    } else {
      window.setTimeout(resolve, 50);
    }
  });
}

function isMobileViewport() {
  return (
    typeof window !== "undefined" &&
    !!window.matchMedia?.(MOBILE_MEDIA_QUERY)?.matches
  );
}

// Boot-time best effort guess of the carousel route scope from the URL path.
// The carousel re-filters with the real route name once the router settles,
// so a wrong guess only means a lazily loaded image later — never a wrong
// render.
export function routeScopeFromLocation(pathname = window.location?.pathname) {
  const path = (pathname || "/").split(/[?#]/, 1)[0];
  if (path === "/" || path === "") {
    return "home";
  }
  if (path.startsWith("/t/")) {
    return "topic";
  }
  if (path.startsWith("/c/") || path === "/categories") {
    return "category";
  }
  if (/^\/(latest|top|new|unread|hot)(\/|$)/.test(path)) {
    return "discovery";
  }
  return "all";
}

function deviceImageUrl(banner, mobileViewport) {
  if (mobileViewport) {
    // Without a mobile variant the <source> falls through to the img src.
    return banner.mobile_image_url || banner.image_url;
  }
  return banner.image_url || banner.mobile_image_url;
}

// The device-appropriate image URL for a banner, shared by the boot preload
// and the carousel's runtime warm-up so both always fetch the same asset.
export function preferredImageUrl(banner) {
  return deviceImageUrl(banner, isMobileViewport());
}

// Users asking the browser to save data get no speculative warm-up at all;
// images load only when their slide actually renders.
export function dataSaverActive() {
  return (
    typeof navigator !== "undefined" && !!navigator.connection?.saveData
  );
}

const warmedUrls = new Set();

// Fetches an image once per browser session; repeat calls (boot preload,
// rotation warm-up, dot hover) collapse into the first one.
export function warmImageUrl(url, { priority } = {}) {
  if (!url || warmedUrls.has(url) || dataSaverActive()) {
    return Promise.resolve();
  }
  warmedUrls.add(url);
  return preloadImage(url, { priority });
}

// Mirrors the carousel's matchesRoute() plus its theme scoping so the warm-up
// only downloads images that can appear on the entry page.
export function visibleImageUrls(banners, routeScope, mobileViewport) {
  const urls = [];
  const seen = new Set();
  for (const banner of banners) {
    if (!banner || banner.blank_image) {
      continue;
    }
    if (!matchesThemeScope(banner)) {
      continue;
    }
    const scope = banner.page_scope;
    const visible =
      scope === "all" ||
      scope === routeScope ||
      (routeScope === "home" && scope === "discovery");
    if (!visible) {
      continue;
    }
    const url = deviceImageUrl(banner, mobileViewport);
    if (url && !seen.has(url)) {
      seen.add(url);
      urls.push(url);
    }
  }
  return urls;
}

async function preloadImages(banners) {
  const urls = visibleImageUrls(banners, routeScopeFromLocation(), isMobileViewport());
  if (urls.length === 0) {
    return;
  }

  // Above the fold: the first slide should not wait behind boot traffic.
  await warmImageUrl(urls[0], { priority: "high" });
  // Only the NEXT slide is warmed during idle time. Autoplay always advances
  // to the next slide, so transitions stay instant, while visitors who never
  // rotate past slide two never download the remaining assets. Anything
  // further is warmed lazily by the carousel (rotation, dot hover) and then
  // cached for the rest of the session.
  await nextIdleTick();
  await warmImageUrl(urls[1]);
}

export function preloadBannerImages() {
  if (preloadPromise) {
    return preloadPromise;
  }

  preloadListPromise = (async () => {
    try {
      const response = await ajax(PRELOAD_ENDPOINT, {
        data: { preload: "1" },
      });
      // The list is cached before the images finish so the carousel can use
      // it even while slow images are still being warmed in the background.
      cachedBanners = Array.isArray(response?.banners) ? response.banners : [];
    } catch {
      // Fail open: the forum must still load when the preload request fails.
      // The carousel falls back to its regular full-list request.
      cachedBanners = null;
    }
  })();

  preloadPromise = preloadListPromise.then(() =>
    preloadImages(cachedBanners || [])
  );

  return preloadPromise;
}

// Resolves as soon as the preload request itself has finished (the banner
// list is cached or the request failed), without waiting for the image
// warm-up. The carousel awaits this on its very first load — bounded by its
// own timeout race — so a warm start deterministically uses the preloaded
// list while app boot itself remains unblocked.
export function whenPreloadListReady() {
  return preloadListPromise ?? Promise.resolve();
}

// Returns the preloaded banner list exactly once and clears the cache so the
// carousel's regular requests take over afterwards. Returns null when the
// preload has not produced a list (yet or at all).
export function takePreloadedBanners() {
  const banners = cachedBanners;
  cachedBanners = null;
  return banners;
}

// Test helper: clears the module-level preload state so the next app boot
// preloads again. The cache and promises otherwise persist across QUnit tests.
export function resetBannerPreload() {
  cachedBanners = null;
  preloadPromise = null;
  preloadListPromise = null;
  warmedUrls.clear();
}
