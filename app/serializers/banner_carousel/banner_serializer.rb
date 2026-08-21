# frozen_string_literal: true

module BannerCarousel
  class BannerSerializer < ApplicationSerializer
    attributes :id,
               :title,
               :subtitle,
               :image_url,
               :mobile_image_url,
               :target_url,
               :alt_text,
               :page_scope,
               :blank_image

    def image_url
      object.display_image_url
    end

    def mobile_image_url
      object.display_image_url(mobile: true)
    end
  end
end
