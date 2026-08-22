# frozen_string_literal: true

require "uri"

module BannerCarousel
  class Banner < ActiveRecord::Base
    self.table_name = "banner_carousel_banners"

    PAGE_SCOPES = %w[all home discovery category topic].freeze
    URL_ATTRIBUTES = %i[image_url mobile_image_url target_url].freeze
    IMAGE_URL_ATTRIBUTES = %i[image_url mobile_image_url].freeze
    MAX_SUBTITLE_LENGTH = 2_000
    MAX_POSITION = 2_147_483_647
    # An empty theme_ids list means "every theme"; a non-empty list restricts
    # the banner to the listed interface themes.
    MAX_THEME_IDS = 100

    belongs_to :upload, class_name: "::Upload", optional: true
    belongs_to :mobile_upload, class_name: "::Upload", optional: true
    belongs_to :created_by, class_name: "::User", optional: true
    has_many :upload_references, as: :target, dependent: :destroy

    validates :title, length: { maximum: 200 }
    validates :subtitle, length: { maximum: MAX_SUBTITLE_LENGTH }
    validates :alt_text, length: { maximum: 500 }
    validates :image_url, :mobile_image_url, :target_url, length: { maximum: 2000 }
    validates :position,
              numericality: {
                only_integer: true,
                greater_than_or_equal_to: 0,
                less_than_or_equal_to: MAX_POSITION,
              }
    validate :image_or_placeholder
    validate :page_scope_is_supported
    validate :theme_ids_are_supported
    validate :valid_schedule
    validate :safe_urls
    validate :configured_upload_urls_are_publishable
    validate :uploads_are_publishable

    before_validation :normalize_urls
    after_save :sync_upload_references, if: :saved_change_to_upload_sources?
    after_commit :invalidate_public_payload_cache
    after_commit :ensure_image_variants, if: :saved_change_to_upload_sources?

    scope :ordered, -> { order(position: :asc, id: :asc) }
    scope :enabled_now, -> {
      now = Time.current
      where(enabled: true).where("starts_at IS NULL OR starts_at <= ?", now).where(
        "ends_at IS NULL OR ends_at > ?",
        now,
      )
    }

    def self.detach_upload(upload)
      referenced_banner_ids =
        UploadReference.where(upload_id: upload.id, target_type: name).select(:target_id)
      candidates = where(id: referenced_banner_ids)
      candidates = candidates.or(where(upload_id: upload.id))
      candidates = candidates.or(where(mobile_upload_id: upload.id))

      detached = false
      candidates.find_each do |banner|
        detached = banner.send(:detach_upload_record, upload) || detached
      end
      # detach_upload_record writes with update_columns, which skips callbacks,
      # so sweep the public payload here when a banner actually changed.
      PublicBannerCache.invalidate if detached
    end

    def self.lock_for_reorder!
      quoted_table_name = connection.quote_table_name(table_name)
      connection.execute("LOCK TABLE #{quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
    end

    # The page scopes a given route is allowed to see, always starting with
    # "all". Shared by for_route (SQL) and filter_serialized_for_route
    # (pre-serialized hashes) so both stay in lockstep.
    def self.allowed_page_scopes(route_name)
      route = route_name.to_s
      return %w[all] if route.blank? || route == "all"

      case route
      when "home", "discovery.latest", "discovery.index"
        # The homepage is also a topic-list page (e.g. Latest), so banners
        # scoped to `discovery` must be visible on the homepage too.
        %w[all home discovery]
      when "discovery"
        %w[all discovery]
      when "category", "discovery.categories", "discovery.subcategories"
        %w[all category]
      when "topic"
        %w[all topic]
      else
        if route.start_with?("topic")
          %w[all topic]
        elsif route.include?("category")
          %w[all category]
        elsif route.start_with?("discovery.")
          %w[all discovery]
        else
          %w[all]
        end
      end
    end

    def self.for_route(route_name:)
      enabled_now.ordered.where(page_scope: allowed_page_scopes(route_name))
    end

    # Filters pre-serialized banner hashes (see PublicBannerCache) with the
    # same scope rules as for_route, without touching the database.
    def self.filter_serialized_for_route(serialized, route_name)
      allowed = allowed_page_scopes(route_name)
      serialized.select { |hash| allowed.include?(hash["page_scope"]) }
    end

    # Resolves every local upload URL referenced by the given banners in bulk:
    # one exact-URL query up front, then core's short-URL resolver only for
    # the few URLs it did not match. Replaces the per-banner per-attribute
    # Upload.get_from_url calls (up to 3 queries per banner) with a single
    # query on the common path.
    def self.upload_lookup_cache_for(banners)
      urls =
        banners
          .flat_map { |banner| URL_ATTRIBUTES.map { |attribute| banner.public_send(attribute) } }
          .compact
          .map(&:to_s)
          .uniq
          .select { |url| Discourse.store.has_been_uploaded?(url) }
      return {} if urls.empty?

      cache = {}
      Upload.where(url: urls).find_each { |upload| cache[upload.url] = upload }
      urls.each do |url|
        next if cache.key?(url)

        # Short URLs and escaped forms miss the exact match; fall back to core.
        cache[url] = Upload.get_from_url(url)
      end
      cache
    end

    def display_image_url(mobile: false)
      upload_record = mobile ? mobile_upload : upload
      configured_url = mobile ? mobile_image_url : image_url
      if upload_record.blank?
        return UrlHelper.cook_url(configured_url, secure: false) if configured_url.present?

        return
      end

      UrlHelper.cook_url(upload_record.url, secure: upload_record.secure?)
    end

    # "…960w, …1920w" srcset for the device's backing upload, or nil when no
    # variants exist (small originals, external URLs, or failed generation).
    # Widths are declared so the browser can pick the smallest sufficient one.
    def variant_srcset(mobile: false)
      record = mobile ? mobile_upload : upload
      return if record.blank?

      variants = ImageVariants.variants_for(record)
      return if variants.blank?

      variants
        .sort_by { |width, _| width }
        .map { |width, url| "#{UrlHelper.cook_url(url, secure: false)} #{width}w" }
        .join(", ")
    end

    def publicly_publishable?(upload_cache = {})
      referenced_uploads(upload_cache).none?(&:secure?)
    end

    # Sanitizes on assignment so the integer[] attribute always receives clean
    # integers: ActiveRecord would otherwise coerce junk silently ("abc" -> 0)
    # or drop a comma-joined string entirely before any callback runs. Must
    # stay public — attribute assignment dispatches through public_send.
    def theme_ids=(value)
      raw = value.is_a?(String) ? value.split(",") : value
      cleaned =
        Array(raw)
          .filter_map { |entry| Integer(entry, exception: false) }
          .uniq
          .sort
      super(cleaned)
    end

    private

    def detach_upload_record(upload)
      changes = {}
      desktop_removed = upload_id == upload.id
      desktop_url_removed = false
      changes[:upload_id] = nil if desktop_removed
      changes[:mobile_upload_id] = nil if mobile_upload_id == upload.id

      URL_ATTRIBUTES.each do |attribute|
        referenced_upload = upload_from_local_url(public_send(attribute))
        next unless referenced_upload&.id == upload.id

        changes[attribute] = nil
        desktop_url_removed = true if attribute == :image_url
      end

      remaining_desktop_upload_id = changes.fetch(:upload_id, upload_id)
      remaining_image_url = changes.fetch(:image_url, image_url)
      if (desktop_removed || desktop_url_removed) && remaining_desktop_upload_id.blank? &&
           remaining_image_url.blank?
        changes[:blank_image] = true
      end

      return false if changes.blank?

      update_columns(changes.merge(updated_at: Time.current))
      true
    end

    def image_or_placeholder
      return if blank_image? || image_url.present? || upload_id.present?

      errors.add(:image_url, I18n.t("discourse_banner_carousel.errors.image_required"))
    end

    def valid_schedule
      return if starts_at.blank? || ends_at.blank?
      return if ends_at > starts_at

      errors.add(:ends_at, :invalid)
    end

    def page_scope_is_supported
      return if PAGE_SCOPES.include?(page_scope)

      errors.add(
        :page_scope,
        :invalid_page_scope,
        message: I18n.t("discourse_banner_carousel.errors.invalid_page_scope"),
      )
    end

    # Existence is only checked while the list itself changes so a theme that
    # is deleted later never invalidates edits to unrelated banner attributes.
    def theme_ids_are_supported
      return if theme_ids.blank?
      return unless theme_ids_changed?

      if theme_ids.length > MAX_THEME_IDS
        errors.add(
          :theme_ids,
          :too_many_themes,
          message: I18n.t("discourse_banner_carousel.errors.too_many_themes", count: MAX_THEME_IDS),
        )
        return
      end

      missing = theme_ids.reject { |id| Theme.exists?(id: id) }
      return if missing.empty?

      errors.add(
        :theme_ids,
        :invalid_theme_ids,
        message: I18n.t("discourse_banner_carousel.errors.invalid_theme_ids"),
      )
    end

    def safe_urls
      URL_ATTRIBUTES.each do |attribute|
        value = public_send(attribute).to_s.strip
        next if value.blank? || safe_url?(value)

        errors.add(
          attribute,
          :invalid_url,
          message: I18n.t("discourse_banner_carousel.errors.invalid_url"),
        )
      end
    end

    def configured_upload_urls_are_publishable
      URL_ATTRIBUTES.each do |attribute|
        value = public_send(attribute)
        next if value.blank?

        record = upload_from_local_url(value)
        next if record.blank?

        if record.secure?
          errors.add(
            attribute,
            :secure_upload_not_allowed,
            message: I18n.t("discourse_banner_carousel.errors.secure_upload_not_allowed"),
          )
        elsif IMAGE_URL_ATTRIBUTES.include?(attribute) &&
              !FileHelper.is_supported_image?("image.#{record.extension}")
          errors.add(
            attribute,
            :upload_must_be_image,
            message: I18n.t("discourse_banner_carousel.errors.upload_must_be_image"),
          )
        end
      end
    end

    def uploads_are_publishable
      { upload_id: upload, mobile_upload_id: mobile_upload }.each do |attribute, record|
        next if public_send(attribute).blank?

        if record.blank?
          errors.add(
            attribute,
            :upload_not_found,
            message: I18n.t("discourse_banner_carousel.errors.upload_not_found"),
          )
        elsif record.secure?
          # Banner data is served by a public endpoint, so a private upload can
          # never be a valid backing image even though its cooked URL is safe.
          errors.add(
            attribute,
            :secure_upload_not_allowed,
            message: I18n.t("discourse_banner_carousel.errors.secure_upload_not_allowed"),
          )
        elsif !FileHelper.is_supported_image?("image.#{record.extension}")
          errors.add(
            attribute,
            :upload_must_be_image,
            message: I18n.t("discourse_banner_carousel.errors.upload_must_be_image"),
          )
        end
      end
    end

    def saved_change_to_upload_sources?
      (URL_ATTRIBUTES + %i[upload_id mobile_upload_id]).any? do |attribute|
        saved_change_to_attribute?(attribute)
      end
    end

    def sync_upload_references
      UploadReference.ensure_exist!(upload_ids: referenced_uploads.map(&:id), target: self)
    end

    def invalidate_public_payload_cache
      PublicBannerCache.invalidate
    end

    # Runs on commit so transactional test fixtures and rolled-back saves
    # never trigger image work. Generation itself is idempotent and cached.
    def ensure_image_variants
      [upload, mobile_upload].each { |record| ImageVariants.variants_for(record) }
    end

    def referenced_uploads(upload_cache = {})
      direct_uploads = [upload, mobile_upload]
      url_uploads =
        URL_ATTRIBUTES.filter_map do |attribute|
          upload_from_local_url(public_send(attribute), upload_cache)
        end
      (direct_uploads + url_uploads).compact.uniq(&:id)
    end

    def upload_from_local_url(value, upload_cache = {})
      return if value.blank? || !Discourse.store.has_been_uploaded?(value)
      return upload_cache[value] if upload_cache.key?(value)

      Upload.get_from_url(value)
    end

    def normalize_urls
      URL_ATTRIBUTES.each do |attribute|
        value = public_send(attribute)
        public_send("#{attribute}=", value.to_s.strip.presence) if value.present?
      end
    end

    def safe_url?(value)
      uri = URI.parse(value)
      # Discourse uploads are commonly represented by relative URLs. Reject
      # protocol-relative URLs so an attacker cannot silently switch schemes.
      return true if uri.relative? && uri.host.blank? && !value.start_with?("//")

      # For absolute URLs, only HTTP(S) is safe to place in an image or link.
      uri.host.present? && %w[http https].include?(uri.scheme&.downcase)
    rescue URI::InvalidURIError
      false
    end
  end
end
