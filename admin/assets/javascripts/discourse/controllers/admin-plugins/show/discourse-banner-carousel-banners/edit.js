import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";
import NewController from "./new";

export default class AdminPluginsBannerCarouselBannersEditController extends NewController {
  @action
  async save(values) {
    if (this.saving) {
      return;
    }

    this.saving = true;
    try {
      const response = await ajax(
        `/admin/plugins/discourse-banner-carousel/banners/${this.model.id}.json`,
        { type: "PUT", data: this.serialize(values) }
      );
      this.model = response.banner;
      this.toasts.success({
        data: { message: i18n("discourse_banner_carousel.admin.save") },
      });
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.saving = false;
    }
  }
}
