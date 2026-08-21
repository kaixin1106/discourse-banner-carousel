import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";

export default class AdminPluginsBannerCarouselBannersEditRoute extends DiscourseRoute {
  model(params) {
    return ajax(
      `/admin/plugins/discourse-banner-carousel/banners/${params.id}.json`
    ).then((response) => response.banner);
  }
}
