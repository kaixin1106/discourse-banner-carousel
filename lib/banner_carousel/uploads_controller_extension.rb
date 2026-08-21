# frozen_string_literal: true

module BannerCarousel
  module UploadsControllerExtension
    extend ActiveSupport::Concern

    BANNER_UPLOAD_ACTIONS = %i[
      create
      generate_presigned_put
      create_multipart
      batch_presign_multipart_parts
      complete_external_upload
      complete_multipart
    ].freeze

    included do
      before_action :ensure_banner_carousel_upload_admin, only: BANNER_UPLOAD_ACTIONS
    end

    private

    def ensure_banner_carousel_upload_admin
      upload_type = banner_carousel_upload_type

      return unless normalized_upload_type(upload_type) == "banner_carousel"

      raise Discourse::InvalidAccess.new unless guardian.is_admin?
    end

    def banner_carousel_upload_type
      case action_name.to_sym
      when :create
        params[:upload_type].presence || params[:type].presence
      when :generate_presigned_put
        params[:type].presence
      when :create_multipart
        params[:upload_type].presence
      when :batch_presign_multipart_parts, :complete_external_upload, :complete_multipart
        external_upload_stub_type
      end
    end

    def external_upload_stub_type
      return if params[:unique_identifier].blank?

      ExternalUploadStub.where(
        unique_identifier: params[:unique_identifier],
        created_by_id: current_user&.id,
      ).pick(:upload_type)
    end

    def normalized_upload_type(upload_type)
      upload_type.to_s.parameterize(separator: "_")[0..50]
    end
  end
end
