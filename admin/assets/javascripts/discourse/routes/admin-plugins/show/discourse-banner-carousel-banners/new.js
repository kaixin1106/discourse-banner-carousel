import DiscourseRoute from "discourse/routes/discourse";

export default class AdminPluginsBannerCarouselBannersNewRoute extends DiscourseRoute {
  model() {
    return {
      title: "",
      subtitle: "",
      image_url: "",
      mobile_image_url: "",
      target_url: "",
      alt_text: "",
      page_scope: "all",
      theme_ids: [],
      enabled: true,
      blank_image: false,
      position: 0,
      starts_at: "",
      ends_at: "",
      upload_id: "",
      mobile_upload_id: "",
    };
  }
}
