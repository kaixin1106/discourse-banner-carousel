# frozen_string_literal: true

# name: discourse-banner-carousel
# about: Provides a scheduled, route-aware banner carousel outside the main layout.
# version: 0.1.0
# authors: MeowPy
# required_version: 2026.8.0-latest.1

require_relative "lib/banner_carousel/animation_settings"

register_asset "stylesheets/common/banner-carousel.scss"
register_svg_icon "chevron-left"
register_svg_icon "chevron-right"
register_svg_icon "pause"
register_svg_icon "play"

add_admin_route "discourse_banner_carousel.title", "discourse-banner-carousel", use_new_show_route: true

module ::BannerCarousel
  PLUGIN_NAME = "discourse-banner-carousel"
end

after_initialize do
  require_relative "lib/banner_carousel/public_banner_cache"
  require_relative "lib/banner_carousel/image_variants"
  require_relative "app/models/banner_carousel/banner"
  require_relative "app/serializers/banner_carousel/banner_serializer"
  require_relative "app/serializers/banner_carousel/admin_banner_serializer"
  require_relative "app/controllers/banner_carousel/admin_controller"
  require_relative "app/controllers/banner_carousel/banners_controller"
  require_relative "lib/banner_carousel/uploads_controller_extension"

  reloadable_patch do
    UploadsController.include(BannerCarousel::UploadsControllerExtension)
  end

  # Banner images are exposed by a public endpoint, including on sites that
  # otherwise use secure uploads. The model still rejects any pre-existing
  # secure upload supplied through the API.
  UploadSecurity.register_custom_public_type("banner_carousel")
  add_model_callback(Upload, :before_destroy, prepend: true) do
    BannerCarousel::Banner.detach_upload(self)
  end

  Discourse::Application.routes.append do
    scope "/banner-carousel", defaults: { format: :json } do
      get "/banners" => "banner_carousel/banners#index"
    end

    scope "/admin/plugins/discourse-banner-carousel", constraints: AdminConstraint.new do
      scope format: false do
        get "/banners" => "banner_carousel/admin#index"
        get "/banners/new" => "banner_carousel/admin#index"
        get "/banners/:id/edit" => "banner_carousel/admin#index", constraints: { id: /\d+/ }
      end

      scope defaults: { format: :json } do
        get "/banners" => "banner_carousel/banners#admin_index"
        put "/banners/reorder" => "banner_carousel/banners#reorder"
        get "/banners/:id" => "banner_carousel/banners#admin_show", constraints: { id: /\d+/ }
        post "/banners" => "banner_carousel/banners#create"
        put "/banners/:id" => "banner_carousel/banners#update", constraints: { id: /\d+/ }
        delete "/banners/:id" => "banner_carousel/banners#destroy", constraints: { id: /\d+/ }
      end
    end
  end
end
