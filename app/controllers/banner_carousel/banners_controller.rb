# frozen_string_literal: true

require "time"

module BannerCarousel
  class BannersController < ::ApplicationController
    requires_plugin BannerCarousel::PLUGIN_NAME

    before_action :ensure_admin, except: :index
    before_action :set_banner, only: %i[admin_show update destroy]

    skip_before_action :check_xhr, only: :index

    def index
      payload = PublicBannerCache.payload
      banners = Array(payload[:banners])
      # Weak validator: the digest covers the full active list while the
      # response body may be a route-filtered slice of it. The short max-age
      # lets open tabs serve the payload from local memory without even a
      # conditional request; live changes arrive out-of-band via MessageBus,
      # whose handler revalidates with a cache-busting parameter.
      etag = %(W/"#{payload[:digest]}")
      response.headers["ETag"] = etag
      response.headers["Cache-Control"] = "private, max-age=120"

      # if_none_match is nil when the header is absent (mini-profiler masks
      # this in development by blanking the header), so the nil-safe accessor
      # is required here.
      if request.if_none_match_etags.include?(etag)
        head :not_modified
        return
      end

      if preload_request?
        # The boot preload and the carousel both work on the full active list;
        # route scoping happens client-side so navigation never refetches.
        serialized = banners
      else
        route_name = params[:route_name].presence || params[:route].presence
        if route_name.present?
          serialized = Banner.filter_serialized_for_route(banners, route_name)
        else
          # Without a route (for example, a third-party API client), only
          # banners explicitly marked for every page and every theme are
          # returned.
          serialized =
            banners.select do |banner|
              banner["page_scope"] == "all" && Array(banner["theme_ids"]).empty?
            end
        end
      end

      render_json_dump(banners: serialized, digest: payload[:digest])
    end

    def admin_index
      banners = Banner.includes(:upload, :mobile_upload).ordered
      render_json_dump(
        banners: serialize_data(banners, AdminBannerSerializer, root: false),
      )
    end

    def admin_show
      render_json_dump(banner: serialize_data(@banner, AdminBannerSerializer, root: false))
    end

    def create
      attributes = banner_params
      return render_invalid_datetime if @invalid_datetime_attribute

      banner = Banner.new(attributes.merge(created_by_id: current_user.id))
      if banner.save
        PublicBannerCache.invalidate
        render_json_dump(
          { banner: serialize_data(banner, AdminBannerSerializer, root: false) },
          status: :created,
        )
      else
        render_json_error(banner)
      end
    end

    def update
      attributes = banner_params
      return render_invalid_datetime if @invalid_datetime_attribute

      if @banner.update(attributes)
        PublicBannerCache.invalidate
        render_json_dump(banner: serialize_data(@banner, AdminBannerSerializer, root: false))
      else
        render_json_error(@banner)
      end
    end

    def destroy
      @banner.destroy!
      PublicBannerCache.invalidate
      render json: success_json
    end

    def reorder
      raw_ids = params[:ids]
      ids =
        if raw_ids.is_a?(Array)
          raw_ids.map { |id| Integer(id, exception: false) }
        else
          []
        end
      if !raw_ids.is_a?(Array) || ids.any?(&:nil?) || ids.uniq.length != ids.length
        return render_json_error(
          I18n.t("discourse_banner_carousel.errors.invalid_order"),
          status: :unprocessable_entity,
        )
      end

      reordered =
        Banner.transaction do
          Banner.lock_for_reorder!
          existing_ids = Banner.order(:id).pluck(:id)
          next false unless ids.sort == existing_ids

          # One statement instead of one UPDATE per banner keeps the write
          # under the table lock short. `ids` are validated Integers above.
          updated_at = Time.current
          positions = ids.each_with_index.map { |id, index| "WHEN #{id} THEN #{index}" }.join(" ")
          Banner.where(id: ids).update_all(
            ["position = CASE id #{positions} END, updated_at = ?", updated_at],
          )
          true
        end

      unless reordered
        return render_json_error(
          I18n.t("discourse_banner_carousel.errors.invalid_order"),
          status: :unprocessable_entity,
        )
      end

      # update_all skips model callbacks, so sweep the public payload here.
      PublicBannerCache.invalidate

      banners = Banner.includes(:upload, :mobile_upload).ordered
      render_json_dump(banners: serialize_data(banners, AdminBannerSerializer, root: false))
    end

    private

    def preload_request?
      %w[1 true yes].include?(params[:preload].to_s.downcase)
    end

    def set_banner
      @banner = Banner.find_by(id: params[:id])
      raise Discourse::NotFound if @banner.nil?
    end

    def banner_params
      source =
        if params[:banner].is_a?(ActionController::Parameters)
          params[:banner]
        else
          params
        end
      permitted =
        source.permit(
          :title,
          :subtitle,
          :image_url,
          :mobile_image_url,
          :target_url,
          :alt_text,
          :page_scope,
          :theme_ids,
          :enabled,
          :blank_image,
          :position,
          :starts_at,
          :ends_at,
          :upload_id,
          :mobile_upload_id,
          theme_ids: [],
        )

      %i[enabled blank_image].each do |attribute|
        next unless permitted.key?(attribute)

        permitted[attribute] = ActiveModel::Type::Boolean.new.cast(permitted[attribute])
      end

      if permitted.key?(:theme_ids)
        permitted[:theme_ids] =
          Array(permitted[:theme_ids])
            .map { |value| Integer(value, exception: false) }
            .compact
            .uniq
      end

      if permitted.key?(:position)
        permitted[:position] = Integer(permitted[:position], exception: false)
      end
      %i[upload_id mobile_upload_id].each do |attribute|
        next unless permitted.key?(attribute)

        value = permitted[attribute]
        permitted[attribute] = value.blank? ? nil : Integer(value, exception: false) || 0
      end
      %i[starts_at ends_at].each do |attribute|
        next unless permitted.key?(attribute)

        value = permitted[attribute]
        next if value.blank?

        begin
          permitted[attribute] = Time.iso8601(value.to_s)
        rescue ArgumentError
          @invalid_datetime_attribute = attribute
        end
      end

      permitted
    end

    def render_invalid_datetime
      render_json_error(
        I18n.t(
          "discourse_banner_carousel.errors.invalid_datetime",
          attribute: @invalid_datetime_attribute,
        ),
        status: :unprocessable_entity,
      )
    end
  end
end
