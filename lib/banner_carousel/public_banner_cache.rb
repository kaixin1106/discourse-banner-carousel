# frozen_string_literal: true

require "digest"

module BannerCarousel
  # Builds and caches the serialized public banner payload.
  #
  # The public endpoint is hit on every page load and by background refreshes
  # in every open tab, so the DB work (schedule filter, publishability checks,
  # upload URL resolution, serialization) runs at most once per TTL instead of
  # once per request. The cache is swept whenever a banner is written; upload
  # security flips that happen outside this plugin are bounded by the TTL.
  module PublicBannerCache
    CACHE_KEY = "banner_carousel/public-payload/4"
    # Lenient by design: live changes are pushed over MessageBus and clients
    # bust their browser cache when a nudge arrives, so a stale payload only
    # ever survives until the next bus tick or the fallback poll.
    TTL_SECONDS = 300
    MESSAGE_CHANNEL = "/discourse-banner-carousel/changed"

    module_function

    def payload
      Rails.cache.fetch(CACHE_KEY, expires_in: TTL_SECONDS) { build }
    end

    def clear!
      Rails.cache.delete(CACHE_KEY)
    end

    # Sweeps the cached payload and nudges connected clients so open tabs pick
    # the change up on their next MessageBus tick instead of waiting for the
    # fallback poll. Must never break the admin write that triggered it.
    def invalidate
      clear!
      MessageBus.publish(MESSAGE_CHANNEL, {})
    rescue StandardError => e
      Discourse.warn_exception(e, message: "banner carousel cache invalidation failed")
    end

    def build
      banners = Banner.includes(:upload, :mobile_upload).enabled_now.ordered.to_a
      upload_cache = Banner.upload_lookup_cache_for(banners)
      # ApplicationSerializer#as_json emits SYMBOL keys, while the route filter
      # and the no-route fallback read these hashes with STRING keys —
      # normalize once here so both shapes agree.
      serialized =
        banners
          .select { |banner| banner.publicly_publishable?(upload_cache) }
          .map { |banner| BannerSerializer.new(banner, root: false).as_json.deep_stringify_keys }

      {
        banners: serialized,
        digest: Digest::MD5.hexdigest(JSON.generate(serialized)),
      }
    end
  end
end
