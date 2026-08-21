import { ajax } from "discourse/lib/ajax";

// Every active banner image (desktop and mobile) is fetched during the forum's
// boot/loading phase to warm the browser cache. The preload is intentionally
// non-blocking: it never delays the first paint or the splash screen removal.
// When the preload request wins the race against the carousel's first
// route-scoped load, the carousel renders straight from the warmed cache with
// no extra request; otherwise the carousel's regular request takes over and
// the preloaded images simply arrive from cache as slides change.
export const PRELOAD_ENDPOINT = "/banner-carousel/banners.json";

let cachedBanners = null;
let preloadPromise = null;
let preloadListPromise = null;

function preloadImage(url) {
  return new Promise((resolve) => {
    if (typeof Image === "undefined") {
      resolve();
      return;
    }

    const image = new Image();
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

function imageUrlsFor(banners) {
  const urls = [];
  for (const banner of banners) {
    if (banner?.blank_image) {
      continue;
    }
    for (const attribute of ["image_url", "mobile_image_url"]) {
      const url = banner[attribute];
      if (url && !urls.includes(url)) {
        urls.push(url);
      }
    }
  }
  return urls;
}

async function preloadImages(banners) {
  await Promise.all(imageUrlsFor(banners).map((url) => preloadImage(url)));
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
      // The carousel falls back to its regular route-scoped request.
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
// warm-up. The carousel awaits this on its very first load so a warm start
// deterministically uses the preloaded list — while app boot itself remains
// unblocked.
export function whenPreloadListReady() {
  return preloadListPromise ?? Promise.resolve();
}

// Returns the preloaded banner list exactly once and clears the cache so the
// carousel's regular route-scoped requests take over afterwards. Returns null
// when the preload has not produced a list (yet or at all).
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
}
