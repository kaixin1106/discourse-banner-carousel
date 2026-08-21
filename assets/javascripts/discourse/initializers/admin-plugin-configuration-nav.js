import { withPluginApi } from "discourse/lib/plugin-api";

const PLUGIN_ID = "discourse-banner-carousel";

export default {
  name: "discourse-banner-carousel-admin-plugin-configuration-nav",

  initialize(container) {
    const currentUser = container.lookup("service:current-user");
    if (!currentUser?.admin) {
      return;
    }

    withPluginApi((api) => {
      api.addAdminPluginConfigurationNav(PLUGIN_ID, [
        {
          label: "discourse_banner_carousel.admin.title",
          route: "adminPlugins.show.discourse-banner-carousel-banners",
          description: "discourse_banner_carousel.admin.description",
        },
      ]);
    });
  },
};
