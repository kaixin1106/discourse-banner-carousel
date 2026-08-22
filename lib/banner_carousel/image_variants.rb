# frozen_string_literal: true

module BannerCarousel
  # Generates downscaled variants for upload-backed banner images so a single
  # ultra-high-resolution source can serve every device cheaply — and, more
  # importantly for smoothness, without forcing phones to decode a huge
  # bitmap mid-transition.
  #
  # The admin uploads one large asset; visitors receive the smallest variant
  # that covers their viewport (exposed as srcset by the serializer, chosen by
  # the browser). Variant URLs live in the Rails cache keyed by upload id +
  # sha1, so they survive across payload rebuilds and are regenerated
  # opportunistically whenever the cache goes cold.
  #
  # Everything degrades gracefully: when the resize fails or Discourse's
  # OptimizedImage service is unavailable, the variant set stays empty and the
  # serializer falls back to the original image URL. Upscaling is never done —
  # originals narrower than the smallest variant get no srcset at all.
  module ImageVariants
    VARIANT_WIDTHS = [960, 1920].freeze
    CACHE_KEY_PREFIX = "banner_carousel/variants/"
    NO_VARIANTS = {}.freeze

    module_function

    def variants_for(upload)
      return NO_VARIANTS if upload.blank?

      Rails.cache.fetch(cache_key(upload), expires_in: 1.week) do
        generate_for(upload)
      end
    end

    def cache_key(upload)
      "#{CACHE_KEY_PREFIX}#{upload.id}/#{upload.sha1}"
    end

    def generate_for(upload)
      return NO_VARIANTS if upload.blank? || upload.width.to_i <= VARIANT_WIDTHS.min

      variants = {}
      VARIANT_WIDTHS.each do |width|
        # Never upscale: an original narrower than the tier would only grow.
        next if upload.width.to_i <= width

        url = create_variant(upload, width)
        variants[width] = url if url.present?
      end
      variants
    end

    def create_variant(upload, width)
      return if !defined?(OptimizedImage)

      # Core's OptimizedImage.create_for keeps the aspect ratio, stores the
      # derivative through the configured store (local or S3) and returns its
      # URL. Guarded so an API drift degrades to the original image instead of
      # breaking saves or renders.
      url = OptimizedImage.create_for(upload, width)
      url if url.is_a?(String) && url.present?
    rescue StandardError => e
      Discourse.warn_exception(
        e,
        message: "banner carousel variant generation failed (#{width}w, upload #{upload.id})",
      )
      nil
    end
  end
end
