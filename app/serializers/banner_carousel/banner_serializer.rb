# frozen_string_literal: true

module BannerCarousel
  class BannerSerializer < ApplicationSerializer
    attributes :id,
               :title,
               :subtitle,
               :image_url,
               :image_srcset,
               :image_width,
               :image_height,
               :mobile_image_url,
               :mobile_image_srcset,
               :mobile_image_width,
               :mobile_image_height,
               :target_url,
               :alt_text,
               :page_scope,
               :theme_ids,
               :blank_image

    def image_url
      object.display_image_url
    end

    # Downscaled variant URLs with width descriptors; nil when the backing
    # upload has no variants (small originals, external URLs, failed
    # generation) and the plain image_url should be used as-is.
    def image_srcset
      object.variant_srcset(mobile: false)
    end

    # Intrinsic dimensions let the browser reserve the right box before the
    # image arrives, which keeps the carousel free of layout shift.
    def image_width
      positive_upload_dimension(object.upload&.width)
    end

    def image_height
      positive_upload_dimension(object.upload&.height)
    end

    def mobile_image_url
      object.display_image_url(mobile: true)
    end

    def mobile_image_srcset
      object.variant_srcset(mobile: true)
    end

    def mobile_image_width
      positive_upload_dimension(object.mobile_upload&.width)
    end

    def mobile_image_height
      positive_upload_dimension(object.mobile_upload&.height)
    end

    private

    def positive_upload_dimension(value)
      value.to_i.positive? ? value : nil
    end
  end
end
