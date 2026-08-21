# frozen_string_literal: true

module BannerCarousel
  class AdminController < ::Admin::AdminController
    requires_plugin BannerCarousel::PLUGIN_NAME

    def index
      render html: "", layout: "admin"
    end
  end
end
