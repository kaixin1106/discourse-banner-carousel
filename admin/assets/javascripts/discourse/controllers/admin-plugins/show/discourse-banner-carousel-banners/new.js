import { tracked } from "@glimmer/tracking";
import Controller from "@ember/controller";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

export default class AdminPluginsBannerCarouselBannersNewController extends Controller {
  @service router;
  @service toasts;

  @tracked saving = false;

  @action
  cancel() {
    this.router.transitionTo(
      "adminPlugins.show.discourse-banner-carousel-banners"
    );
  }

  @action
  async save(values) {
    if (this.saving) {
      return;
    }

    this.saving = true;
    try {
      const response = await ajax(
        "/admin/plugins/discourse-banner-carousel/banners.json",
        { type: "POST", data: this.serialize(values) }
      );
      this.toasts.success({
        data: { message: i18n("discourse_banner_carousel.admin.save") },
      });
      this.router.transitionTo(
        "adminPlugins.show.discourse-banner-carousel-banners.edit",
        response.banner.id
      );
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.saving = false;
    }
  }

  serialize(values) {
    const serializeDate = (value) => {
      if (!value) {
        return null;
      }
      const date = new Date(value);
      return Number.isNaN(date.getTime()) ? null : date.toISOString();
    };

    return {
      ...values,
      position: Number(values.position || 0),
      upload_id: values.upload_id || null,
      mobile_upload_id: values.mobile_upload_id || null,
      theme_ids: (values.theme_ids || []).map(Number),
      starts_at: serializeDate(values.starts_at),
      ends_at: serializeDate(values.ends_at),
    };
  }
}
