import { tracked } from "@glimmer/tracking";
import Controller from "@ember/controller";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

const ENDPOINT = "/admin/plugins/discourse-banner-carousel/banners";

export default class AdminPluginsBannerCarouselBannersIndexController extends Controller {
  @service dialog;
  @service toasts;

  @tracked banners = [];
  @tracked pending = false;

  setBanners(banners) {
    this.banners = banners;
  }

  @action
  async toggle(banner) {
    if (this.pending) {
      return;
    }

    this.pending = true;
    try {
      const response = await ajax(`${ENDPOINT}/${banner.id}.json`, {
        type: "PUT",
        data: { enabled: !banner.enabled },
      });
      this.banners = this.banners.map((item) =>
        item.id === response.banner.id ? response.banner : item
      );
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.pending = false;
    }
  }

  @action
  async move(banner, direction) {
    if (this.pending) {
      return;
    }

    const index = this.banners.findIndex((item) => item.id === banner.id);
    const target = index + direction;
    if (index < 0 || target < 0 || target >= this.banners.length) {
      return;
    }

    const ids = this.banners.map((item) => item.id);
    [ids[index], ids[target]] = [ids[target], ids[index]];

    this.pending = true;
    try {
      const response = await ajax(`${ENDPOINT}/reorder.json`, {
        type: "PUT",
        data: { ids },
      });
      this.banners = response.banners || this.banners;
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.pending = false;
    }
  }

  @action
  async destroy(banner) {
    if (this.pending) {
      return;
    }

    this.pending = true;
    try {
      const confirmed = await this.dialog.confirm({
        message: i18n("discourse_banner_carousel.admin.delete_confirm"),
      });
      if (!confirmed) {
        return;
      }

      await ajax(`${ENDPOINT}/${banner.id}.json`, { type: "DELETE" });
      this.banners = this.banners.filter((item) => item.id !== banner.id);
      this.toasts.success({
        data: { message: i18n("discourse_banner_carousel.admin.delete") },
      });
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.pending = false;
    }
  }
}
