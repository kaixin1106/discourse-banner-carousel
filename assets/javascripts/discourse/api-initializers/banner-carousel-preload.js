import { withPluginApi } from "discourse/lib/plugin-api";
import { isTesting } from "discourse/lib/environment";
import { preloadBannerImages } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

// Warms the banner image cache while the forum boots. This is deliberately
// non-blocking: the splash screen is removed by core on the first
// routeDidChange exactly as it would be without the plugin, and the carousel
// consumes the preloaded list only if its first load happens to race ahead of
// it (see lib/banner-preload.js).
export default {
  name: "discourse-banner-carousel-preload",

  initialize() {
    if (isTesting()) {
      // The QUnit harness boots the app once per module; a boot-time request
      // nothing mocked would dangle and poison test isolation. Tests that
      // exercise preloading register their own endpoints and call
      // preloadBannerImages directly.
      return;
    }
    withPluginApi(() => {
      preloadBannerImages();
    });
  },
};
