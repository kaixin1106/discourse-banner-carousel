import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";

const ENDPOINT = "/admin/plugins/discourse-banner-carousel/banners.json";

export default class AdminPluginsBannerCarouselBannersIndexRoute extends DiscourseRoute {
  async model() {
    const response = await ajax(ENDPOINT);
    return { banners: response.banners || [] };
  }

  setupController(controller, model) {
    super.setupController(controller, model);
    controller.setBanners(model.banners || []);
  }
}
