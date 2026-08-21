import { withPluginApi } from "discourse/lib/plugin-api";
import { preloadBannerImages } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

// Warms the banner image cache while the forum boots. This is deliberately
// non-blocking: the splash screen is removed by core on the first
// routeDidChange exactly as it would be without the plugin, and the carousel
// consumes the preloaded list only if its first load happens to race ahead of
// it (see lib/banner-preload.js).
export default {
  name: "discourse-banner-carousel-preload",

  initialize() {
    withPluginApi(() => {
      preloadBannerImages();
    });
  },
};
