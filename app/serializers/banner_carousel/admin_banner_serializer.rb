# frozen_string_literal: true

module BannerCarousel
  class AdminBannerSerializer < BannerSerializer
    attributes :enabled,
               :position,
               :starts_at,
               :ends_at,
               :upload_id,
               :mobile_upload_id,
               :upload_url,
               :mobile_upload_url,
               :created_at,
               :updated_at

    def image_url
      object.image_url
    end

    def mobile_image_url
      object.mobile_image_url
    end

    def upload_url
      object.upload.present? ? object.display_image_url : nil
    end

    def mobile_upload_url
      object.mobile_upload.present? ? object.display_image_url(mobile: true) : nil
    end
  end
end
