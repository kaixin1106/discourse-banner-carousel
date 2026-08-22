# frozen_string_literal: true

RSpec.describe BannerCarousel::BannersController do
  before do
    enable_current_plugin
    # The public payload cache is shared state; start every example cold.
    BannerCarousel::PublicBannerCache.clear!
  end

  fab!(:admin)
  fab!(:user)

  def banner_attributes(overrides = {})
    {
      title: "Release notes",
      image_url: "https://cdn.example.test/release-notes.png",
      page_scope: "all",
      enabled: true,
      position: 0,
    }.merge(overrides)
  end

  describe "GET /banner-carousel/banners.json" do
    it "is public and returns only active banners for the requested route" do
      all_pages = BannerCarousel::Banner.create!(banner_attributes(position: 1))
      BannerCarousel::Banner.create!(banner_attributes(page_scope: "topic"))
      BannerCarousel::Banner.create!(banner_attributes(enabled: false))

      get "/banner-carousel/banners.json", params: { route: "discovery.latest" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq([all_pages.id])
      expect(response.parsed_body["banners"].first).not_to include(
        "enabled",
        "upload_id",
        "created_at",
      )
    end

    it "supports the category and topic scopes" do
      category_banner =
        BannerCarousel::Banner.create!(banner_attributes(page_scope: "category"))
      topic = BannerCarousel::Banner.create!(banner_attributes(page_scope: "topic"))

      get "/banner-carousel/banners.json", params: { route: "category" }
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [category_banner.id],
      )

      get "/banner-carousel/banners.json", params: { route: "topic.fromParams" }
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq([topic.id])

      get "/banner-carousel/banners.json", params: { route_name: "topic.fromParams" }
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq([topic.id])
    end

    it "only returns all-page banners when no route is supplied" do
      all_pages = BannerCarousel::Banner.create!(banner_attributes(page_scope: "all"))
      BannerCarousel::Banner.create!(banner_attributes(page_scope: "category"))
      BannerCarousel::Banner.create!(banner_attributes(page_scope: "topic"))

      get "/banner-carousel/banners.json"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq([all_pages.id])
    end

    it "exposes theme_ids and excludes theme-restricted banners without a route" do
      theme = Fabricate(:theme)
      unrestricted = BannerCarousel::Banner.create!(banner_attributes(position: 0))
      restricted =
        BannerCarousel::Banner.create!(
          banner_attributes(theme_ids: [theme.id], position: 1),
        )

      # The preload serves the full list; theme scoping is applied client-side.
      get "/banner-carousel/banners.json", params: { preload: "1" }
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [unrestricted.id, restricted.id],
      )
      expect(
        response.parsed_body["banners"].find { |b| b["id"] == restricted.id },
      ).to include("theme_ids" => [theme.id])

      # Without route (or theme) context, only banners shown everywhere remain.
      get "/banner-carousel/banners.json"
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [unrestricted.id],
      )
    end

    it "returns every active banner regardless of scope for the boot preload" do
      home = BannerCarousel::Banner.create!(banner_attributes(page_scope: "home", position: 0))
      discovery =
        BannerCarousel::Banner.create!(banner_attributes(page_scope: "discovery", position: 1))
      topic = BannerCarousel::Banner.create!(banner_attributes(page_scope: "topic", position: 2))
      BannerCarousel::Banner.create!(banner_attributes(enabled: false, page_scope: "all"))

      get "/banner-carousel/banners.json", params: { preload: "1" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [home.id, discovery.id, topic.id],
      )
    end

    it "treats category scope as public page targeting" do
      all_pages = BannerCarousel::Banner.create!(banner_attributes(page_scope: "all"))
      category_banner =
        BannerCarousel::Banner.create!(banner_attributes(page_scope: "category"))

      get "/banner-carousel/banners.json", params: { route: "category" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [all_pages.id, category_banner.id],
      )
    end

    it "treats the explicit categories index as a category page without an ID" do
      category_banner =
        BannerCarousel::Banner.create!(banner_attributes(page_scope: "category"))

      get "/banner-carousel/banners.json", params: { route: "discovery.categories" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |banner| banner["id"] }).to eq(
        [category_banner.id],
      )
    end

    it "excludes a banner when a referenced upload later becomes secure" do
      upload = Fabricate(:upload)
      banner =
        BannerCarousel::Banner.create!(banner_attributes(image_url: nil, upload_id: upload.id))
      upload.update_columns(secure: true)

      get "/banner-carousel/banners.json", params: { route: "all" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |item| item["id"] }).not_to include(banner.id)
    end

    it "serves an ETag and answers 304 while the payload is unchanged" do
      banner = BannerCarousel::Banner.create!(banner_attributes)

      get "/banner-carousel/banners.json"
      expect(response).to have_http_status(:ok)
      etag = response.headers["ETag"]
      expect(etag).to be_present
      # Lenient browser caching: within max-age the tab serves from local
      # memory without even a conditional request; MessageBus nudges bust it.
      # Directive order is not contractual (middleware may re-emit them).
      expect(response.headers["Cache-Control"].split(",").map(&:strip).sort).to eq(
        %w[max-age=120 private],
      )
      expect(response.parsed_body["digest"]).to be_present

      get "/banner-carousel/banners.json",
          headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:not_modified)

      # A different route filter is a different representation of the same
      # entity, so the weak ETag still revalidates to 304.
      get "/banner-carousel/banners.json",
          params: { route: "topic" },
          headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:not_modified)
    end

    it "answers 200 when the request carries no If-None-Match header" do
      # Production has no rack-mini-profiler to blank this header, so
      # `request.if_none_match` is genuinely nil for first visits and stale
      # caches. The controller must use the nil-safe `if_none_match_etags`
      # accessor; `.if_none_match.include?` raised NoMethodError and turned
      # every such request into a 500, which hid all banners.
      banner = BannerCarousel::Banner.create!(banner_attributes)
      allow_any_instance_of(ActionDispatch::Request)
        .to receive(:if_none_match).and_return(nil)

      get "/banner-carousel/banners.json", params: { preload: "1" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["banners"].map { |item| item["id"] }).to eq(
        [banner.id],
      )
    end

    it "invalidates the cached payload when an admin reorders banners" do
      first = BannerCarousel::Banner.create!(banner_attributes(position: 0))
      second =
        BannerCarousel::Banner.create!(banner_attributes(title: "Second", position: 1))

      get "/banner-carousel/banners.json"
      expect(response.parsed_body["banners"].map { |b| b["id"] }).to eq([first.id, second.id])

      sign_in(admin)
      put "/admin/plugins/discourse-banner-carousel/banners/reorder.json",
          params: { ids: [second.id, first.id] }
      expect(response).to have_http_status(:ok)

      get "/banner-carousel/banners.json"
      # The public endpoint must not serve the stale order from cache.
      expect(response.parsed_body["banners"].map { |b| b["id"] }).to eq(
        [second.id, first.id],
      )
    end

    it "invalidates the cached payload when a banner is updated or destroyed" do
      banner = BannerCarousel::Banner.create!(banner_attributes)

      get "/banner-carousel/banners.json"
      expect(response.parsed_body["banners"]).to be_present

      sign_in(admin)
      put "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json",
          params: { enabled: false }
      expect(response).to have_http_status(:ok)

      get "/banner-carousel/banners.json"
      expect(response.parsed_body["banners"]).to be_empty
    end
  end

  describe "admin endpoints" do
    before { sign_in(admin) }

    it "requires an administrator for the index" do
      sign_in(user)

      get "/admin/plugins/discourse-banner-carousel/banners.json"

      expect(response).to have_http_status(:not_found)
    end

    it "creates, updates, reorders, and deletes a banner" do
      post "/admin/plugins/discourse-banner-carousel/banners.json",
           params: { banner: banner_attributes(title: "Created") }

      expect(response).to have_http_status(:created)
      banner = BannerCarousel::Banner.find(response.parsed_body.dig("banner", "id"))
      expect(banner.title).to eq("Created")

      get "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("banner", "id")).to eq(banner.id)

      put "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json",
          params: { enabled: false }
      expect(response).to have_http_status(:ok)
      expect(banner.reload.enabled).to eq(false)

      upload = Fabricate(:upload)
      other =
        BannerCarousel::Banner.create!(
          banner_attributes(title: "Other", position: 1, upload_id: upload.id),
        )
      put "/admin/plugins/discourse-banner-carousel/banners/reorder.json",
          params: { ids: [other.id, banner.id] }
      expect(response).to have_http_status(:ok)
      expect(other.reload.position).to eq(0)
      expect(banner.reload.position).to eq(1)
      serialized_other =
        response.parsed_body["banners"].find { |serialized| serialized["id"] == other.id }
      expect(serialized_other).to include(
        "enabled" => true,
        "position" => 0,
        "upload_id" => upload.id,
        "upload_url" => UrlHelper.cook_url(upload.url, secure: false),
      )
      expect(serialized_other.keys).to include(
        "starts_at",
        "ends_at",
        "mobile_upload_id",
        "created_at",
        "updated_at",
      )

      delete "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json"
      expect(response).to have_http_status(:ok)
      expect(BannerCarousel::Banner.exists?(banner.id)).to eq(false)
    end

    it "creates an image-only banner without a title" do
      post "/admin/plugins/discourse-banner-carousel/banners.json",
           params: {
             banner: banner_attributes.except(:title),
           }

      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("banner", "title")).to be_nil

      banner = BannerCarousel::Banner.find(response.parsed_body.dig("banner", "id"))
      expect(banner.title).to be_nil
      expect(banner.image_url).to eq("https://cdn.example.test/release-notes.png")
    end

    it "persists theme ids supplied as strings and rejects unknown themes" do
      theme = Fabricate(:theme)
      other = Fabricate(:theme)

      post "/admin/plugins/discourse-banner-carousel/banners.json",
           params: {
             banner:
               banner_attributes(
                 theme_ids: [theme.id.to_s, other.id.to_s, other.id.to_s],
               ),
           }

      expect(response).to have_http_status(:created)
      banner = BannerCarousel::Banner.find(response.parsed_body.dig("banner", "id"))
      expect(banner.theme_ids).to contain_exactly(theme.id, other.id)
      expect(response.parsed_body.dig("banner", "theme_ids")).to contain_exactly(
        theme.id,
        other.id,
      )

      put "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json",
          params: { banner: { theme_ids: ["12345678"] } }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(banner.reload.theme_ids).to contain_exactly(theme.id, other.id)
    end

    it "serves the Ember application shell for direct admin deep links" do
      banner = BannerCarousel::Banner.create!(banner_attributes)

      [
        "/admin/plugins/discourse-banner-carousel/banners",
        "/admin/plugins/discourse-banner-carousel/banners/new",
        "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}/edit",
      ].each do |path|
        get path
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("text/html")
      end
    end

    it "rejects malformed nonempty schedule values" do
      %i[starts_at ends_at].each do |attribute|
        expect {
          post "/admin/plugins/discourse-banner-carousel/banners.json",
               params: {
                 banner: banner_attributes(attribute => "not-a-date"),
               }
        }.not_to change { BannerCarousel::Banner.count }

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    it "rejects a schedule whose end is not after its start" do
      starts_at = 2.hours.from_now

      expect {
        post "/admin/plugins/discourse-banner-carousel/banners.json",
             params: {
               banner: banner_attributes(starts_at: starts_at.iso8601, ends_at: starts_at.iso8601),
             }
      }.not_to change { BannerCarousel::Banner.count }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end

    it "rejects a malformed schedule update without changing the banner" do
      banner =
        BannerCarousel::Banner.create!(
          banner_attributes(starts_at: 1.hour.from_now, ends_at: 2.hours.from_now),
        )

      put "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json",
          params: {
            ends_at: "not-a-date",
          }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(banner.reload.ends_at).to be_within(1.second).of(2.hours.from_now)
    end

    it "rejects unsafe link URLs" do
      expect {
        post "/admin/plugins/discourse-banner-carousel/banners.json",
             params: {
               banner: banner_attributes(target_url: "javascript:alert(document.cookie)"),
             }
      }.not_to change { BannerCarousel::Banner.count }

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "rejects missing, secure, and non-image upload IDs" do
      secure_upload = Fabricate(:secure_upload)
      SiteSetting.authorized_extensions = "mp4"
      video_upload = Fabricate(:video_upload)

      [2_147_483_647, secure_upload.id, video_upload.id].each do |upload_id|
        expect {
          post "/admin/plugins/discourse-banner-carousel/banners.json",
               params: {
                 banner: banner_attributes(image_url: nil, upload_id: upload_id),
               }
        }.not_to change { BannerCarousel::Banner.count }

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    it "accepts a public image upload and serializes its cooked URL" do
      upload = Fabricate(:upload)

      post "/admin/plugins/discourse-banner-carousel/banners.json",
           params: {
             banner: banner_attributes(image_url: nil, upload_id: upload.id),
           }

      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("banner", "upload_id")).to eq(upload.id)
      expect(response.parsed_body.dig("banner", "image_url")).to eq(
        nil,
      )
      expect(response.parsed_body.dig("banner", "upload_url")).to eq(
        UrlHelper.cook_url(upload.url, secure: false),
      )
    end

    it "keeps configured URLs separate from upload preview URLs in admin responses" do
      upload = Fabricate(:upload)
      configured_url = "https://cdn.example.test/fallback.png"
      banner =
        BannerCarousel::Banner.create!(
          banner_attributes(image_url: configured_url, upload_id: upload.id),
        )

      get "/admin/plugins/discourse-banner-carousel/banners/#{banner.id}.json"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("banner", "image_url")).to eq(configured_url)
      expect(response.parsed_body.dig("banner", "upload_url")).to eq(
        UrlHelper.cook_url(upload.url, secure: false),
      )
    end

    it "requires the reorder payload to contain every banner exactly once" do
      banner = BannerCarousel::Banner.create!(banner_attributes)
      BannerCarousel::Banner.create!(banner_attributes(title: "Other"))

      put "/admin/plugins/discourse-banner-carousel/banners/reorder.json",
          params: { ids: [banner.id] }

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "rejects malformed reorder IDs instead of silently dropping them" do
      banner = BannerCarousel::Banner.create!(banner_attributes)

      put "/admin/plugins/discourse-banner-carousel/banners/reorder.json",
          params: { ids: [banner.id, "not-an-id"] }

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
