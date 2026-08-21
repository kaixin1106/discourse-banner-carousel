import { withPluginApi } from "discourse/lib/plugin-api";
import BannerCarousel from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel";

export default {
  name: "discourse-banner-carousel",

  initialize() {
    withPluginApi((api) => {
      // This outlet is in application.gjs before #main-outlet-wrapper.
      api.renderInOutlet("below-site-header", BannerCarousel);
    });
  },
};
