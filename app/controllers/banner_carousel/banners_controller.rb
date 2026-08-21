# frozen_string_literal: true

require "time"

module BannerCarousel
  class BannersController < ::ApplicationController
    requires_plugin BannerCarousel::PLUGIN_NAME

    before_action :ensure_admin, except: :index
    before_action :set_banner, only: %i[admin_show update destroy]

    skip_before_action :check_xhr, only: :index

    def index
      if preload_request?
        # The frontend preloads every active banner image while the forum is
        # still booting, regardless of the page scope, so the carousel can
        # render instantly once the user enters.
        banners = Banner.includes(:upload, :mobile_upload).enabled_now.ordered
      else
        route_name = params[:route_name].presence || params[:route].presence
        if route_name.present?
          banners = Banner.for_route(route_name: route_name).includes(:upload, :mobile_upload)
        else
          # Without a route (for example, a third-party API client), only banners
          # explicitly marked for every page are returned.
          banners =
            Banner.where(page_scope: "all").includes(:upload, :mobile_upload).enabled_now.ordered
        end
      end
      banners = banners.select(&:publicly_publishable?)
      render_json_dump(banners: serialize_data(banners, BannerSerializer, root: false))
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
        render_json_dump(banner: serialize_data(@banner, AdminBannerSerializer, root: false))
      else
        render_json_error(@banner)
      end
    end

    def destroy
      @banner.destroy!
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

          updated_at = Time.current
          ids.each_with_index do |id, position|
            Banner.where(id: id).update_all(position: position, updated_at: updated_at)
          end
          true
        end

      unless reordered
        return render_json_error(
          I18n.t("discourse_banner_carousel.errors.invalid_order"),
          status: :unprocessable_entity,
        )
      end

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
          :enabled,
          :blank_image,
          :position,
          :starts_at,
          :ends_at,
          :upload_id,
          :mobile_upload_id,
        )

      %i[enabled blank_image].each do |attribute|
        next unless permitted.key?(attribute)

        permitted[attribute] = ActiveModel::Type::Boolean.new.cast(permitted[attribute])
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
