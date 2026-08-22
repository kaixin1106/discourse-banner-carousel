# frozen_string_literal: true

RSpec.describe BannerCarousel::Banner do
  before { enable_current_plugin }

  def build_banner(attributes = {})
    described_class.new(
      {
        title: "Community update",
        image_url: "https://cdn.example.test/banner.png",
        page_scope: "all",
        enabled: true,
        position: 0,
      }.merge(attributes),
    )
  end

  describe "validations" do
    it "allows an image-only banner without a title" do
      banner = build_banner(title: nil, subtitle: nil)

      expect(banner).to be_valid
    end

    it "limits optional titles to 200 characters" do
      banner = build_banner(title: "a" * 201)

      expect(banner).not_to be_valid
      expect(banner.errors[:title]).not_to be_empty
    end

    it "requires an image unless blank-image mode is enabled" do
      banner = build_banner(image_url: nil)

      expect(banner).not_to be_valid
      expect(banner.errors[:image_url]).to include(
        I18n.t("discourse_banner_carousel.errors.image_required"),
      )
    end

    it "allows a banner with the explicit blank-image placeholder" do
      banner = build_banner(image_url: nil, blank_image: true)

      expect(banner).to be_valid
    end

    it "rejects an unsupported page scope" do
      banner = build_banner(page_scope: "profile")

      expect(banner).not_to be_valid
      expect(banner.errors[:page_scope]).not_to be_empty
    end

    it "accepts an empty or missing theme list as every theme" do
      expect(build_banner(theme_ids: nil)).to be_valid
      expect(build_banner(theme_ids: [])).to be_valid
    end

    it "normalizes theme ids into sorted unique integers" do
      older = Fabricate(:theme)
      newer = Fabricate(:theme)

      banner =
        build_banner(
          theme_ids: [newer.id.to_s, older.id, newer.id, older.id.to_s, "abc"],
        )

      expect(banner).to be_valid
      expect(banner.theme_ids).to eq([older.id, newer.id].sort)
    end

    it "splits a comma-joined theme id string" do
      first = Fabricate(:theme)
      second = Fabricate(:theme)
      banner = build_banner(theme_ids: "#{second.id},#{first.id}")

      expect(banner).to be_valid
      expect(banner.theme_ids).to eq([first.id, second.id].sort)
    end

    it "rejects themes that do not exist while the list is being changed" do
      banner = build_banner(theme_ids: [987_654])

      expect(banner).not_to be_valid
      expect(banner.errors[:theme_ids]).to include(
        I18n.t("discourse_banner_carousel.errors.invalid_theme_ids"),
      )
    end

    it "accepts existing themes and keeps working after they are deleted" do
      theme = Fabricate(:theme)
      banner = build_banner(theme_ids: [theme.id])

      expect(banner).to be_valid

      banner.save!
      theme.destroy!

      # A deleted theme must not invalidate unrelated edits to the banner.
      expect(banner.reload.update!(title: "Renamed")).to eq(true)
      expect(banner.theme_ids).to eq([theme.id])
    end

    it "caps the number of selectable themes" do
      ids = (1..(BannerCarousel::Banner::MAX_THEME_IDS + 1)).to_a
      banner = build_banner(theme_ids: ids)

      expect(banner).not_to be_valid
      expect(banner.errors[:theme_ids]).to include(
        I18n.t(
          "discourse_banner_carousel.errors.too_many_themes",
          count: BannerCarousel::Banner::MAX_THEME_IDS,
        ),
      )
    end

    it "requires the end of a schedule to be after its start" do
      start_time = 1.hour.from_now
      banner = build_banner(starts_at: start_time, ends_at: start_time)

      expect(banner).not_to be_valid
      expect(banner.errors[:ends_at]).not_to be_empty
    end

    it "rejects unsafe URL schemes" do
      banner = build_banner(target_url: "javascript:alert(1)")

      expect(banner).not_to be_valid
      expect(banner.errors[:target_url]).not_to be_empty
    end

    it "accepts root-relative URLs used by Discourse uploads" do
      expect(build_banner(image_url: "/uploads/default/original/1/1.png")).to be_valid
    end

    it "rejects negative positions" do
      banner = build_banner(position: -1)

      expect(banner).not_to be_valid
      expect(banner.errors[:position]).not_to be_empty
    end

    it "rejects an upload ID that does not exist" do
      banner = build_banner(image_url: nil, upload_id: 2_147_483_647)

      expect(banner).not_to be_valid
      expect(banner.errors[:upload_id]).to include(
        I18n.t("discourse_banner_carousel.errors.upload_not_found"),
      )
    end

    it "rejects secure uploads because banners are exposed by a public API" do
      upload = Fabricate(:secure_upload)
      banner = build_banner(image_url: nil, upload: upload)

      expect(banner).not_to be_valid
      expect(banner.errors[:upload_id]).to include(
        I18n.t("discourse_banner_carousel.errors.secure_upload_not_allowed"),
      )
    end

    it "rejects non-image uploads" do
      SiteSetting.authorized_extensions = "mp4"
      upload = Fabricate(:video_upload)
      banner = build_banner(image_url: nil, upload: upload)

      expect(banner).not_to be_valid
      expect(banner.errors[:upload_id]).to include(
        I18n.t("discourse_banner_carousel.errors.upload_must_be_image"),
      )
    end

    it "rejects a secure upload supplied through a local URL" do
      upload = Fabricate(:secure_upload)
      banner = build_banner(image_url: upload.url)

      expect(banner).not_to be_valid
      expect(banner.errors[:image_url]).to include(
        I18n.t("discourse_banner_carousel.errors.secure_upload_not_allowed"),
      )
    end

    it "normalizes surrounding whitespace in URLs" do
      banner = build_banner(image_url: "  https://cdn.example.test/banner.png  ")

      expect(banner).to be_valid
      expect(banner.image_url).to eq("https://cdn.example.test/banner.png")
    end
  end

  describe "upload references" do
    it "keeps references synchronized when uploads change" do
      desktop = Fabricate(:upload)
      mobile = Fabricate(:upload)
      banner = build_banner(image_url: nil, upload: desktop)
      banner.save!

      expect(UploadReference.where(target: banner).pluck(:upload_id)).to contain_exactly(
        desktop.id,
      )

      banner.update!(mobile_upload: mobile)
      expect(UploadReference.where(target: banner).pluck(:upload_id)).to contain_exactly(
        desktop.id,
        mobile.id,
      )

      banner.update!(upload: nil, mobile_upload: nil, blank_image: true)
      expect(UploadReference.where(target: banner)).to be_empty
    end

    it "tracks uploads referenced by configured local URLs" do
      desktop = Fabricate(:upload)
      target = Fabricate(:upload)
      banner = build_banner(image_url: desktop.url, target_url: target.url)
      banner.save!

      expect(UploadReference.where(target: banner).pluck(:upload_id)).to contain_exactly(
        desktop.id,
        target.id,
      )

      banner.update!(image_url: "https://cdn.example.test/banner.png", target_url: nil)
      expect(UploadReference.where(target: banner)).to be_empty
    end

    it "does not treat a matching path on a foreign host as a local upload" do
      upload = Fabricate(:upload)
      foreign_url = "https://foreign.example.test#{upload.url}"
      banner = build_banner(image_url: foreign_url)
      banner.save!

      expect(UploadReference.where(target: banner)).to be_empty
    end

    it "falls back safely when a referenced upload is destroyed" do
      upload = Fabricate(:upload)
      banner = build_banner(image_url: nil, upload: upload)
      banner.save!

      upload.destroy!

      banner.reload
      expect(banner.upload_id).to be_nil
      expect(banner).to be_blank_image
    end

    it "falls back safely when a direct upload reference has drifted" do
      upload = Fabricate(:upload)
      banner = build_banner(image_url: nil, upload: upload)
      banner.save!
      UploadReference.where(target: banner, upload_id: upload.id).delete_all

      upload.destroy!

      banner.reload
      expect(banner.upload_id).to be_nil
      expect(banner).to be_blank_image
    end

    it "clears URL-only sources through their upload reference" do
      upload = Fabricate(:upload)
      banner =
        build_banner(
          image_url: upload.url,
          mobile_image_url: upload.url,
          target_url: upload.url,
        )
      banner.save!

      upload.destroy!

      banner.reload
      expect(
        banner.attributes.values_at("image_url", "mobile_image_url", "target_url"),
      ).to eq([nil, nil, nil])
      expect(banner).to be_blank_image
    end

    it "only visits banners that reference the destroyed upload" do
      upload = Fabricate(:upload)
      build_banner(image_url: nil, upload: upload).save!
      build_banner(title: "Unrelated").save!

      described_class.any_instance.expects(:detach_upload_record).with(upload).once

      upload.destroy!
    end

    it "clears every source when a shared upload is destroyed" do
      upload = Fabricate(:upload)
      banner =
        build_banner(
          image_url: upload.url,
          mobile_image_url: upload.url,
          target_url: upload.url,
          upload: upload,
          mobile_upload: upload,
        )
      banner.save!

      upload.destroy!

      banner.reload
      expect(banner.attributes.values_at("upload_id", "mobile_upload_id")).to eq([nil, nil])
      expect(
        banner.attributes.values_at("image_url", "mobile_image_url", "target_url"),
      ).to eq([nil, nil, nil])
      expect(banner).to be_blank_image
    end
  end

  describe "#publicly_publishable?" do
    it "rejects an upload that becomes secure after the banner was saved" do
      upload = Fabricate(:upload)
      banner = build_banner(image_url: nil, upload: upload)
      banner.save!

      upload.update_columns(secure: true)

      expect(banner.reload).not_to be_publicly_publishable
    end
  end

  describe "#variant_srcset" do
    def wide_upload(width, variant_urls = {})
      upload = Fabricate(:upload)
      upload.update_columns(width: width, height: width / 2)
      variant_urls.each do |variant_width, url|
        OptimizedImage.stubs(:create_for).with(upload, variant_width).returns(url)
      end
      upload
    end

    it "lists generated variants smallest-first with width descriptors" do
      upload =
        wide_upload(
          4000,
          960 => "/uploads/default/optimized/x_960.webp",
          1920 => "/uploads/default/optimized/x_1920.webp",
        )
      banner = build_banner(image_url: nil, upload_id: upload.id)
      banner.save!

      srcset = banner.variant_srcset(mobile: false)

      expect(srcset).to include("/uploads/default/optimized/x_960.webp 960w")
      expect(srcset).to include("/uploads/default/optimized/x_1920.webp 1920w")
      expect(srcset.split(",").first).to include("960w")
    end

    it "never upscales an original narrower than the smallest variant" do
      upload = wide_upload(800)
      OptimizedImage.expects(:create_for).never

      banner = build_banner(image_url: nil, upload_id: upload.id)
      banner.save!

      expect(banner.variant_srcset).to be_nil
    end

    it "falls back to nil for external image URLs" do
      banner = build_banner(image_url: "https://cdn.example.test/banner.png")
      banner.save!

      expect(banner.variant_srcset).to be_nil
    end

    it "resolves the mobile backing upload independently" do
      desktop = wide_upload(800)
      mobile =
        wide_upload(
          4000,
          960 => "/uploads/default/optimized/m_960.webp",
          1920 => "/uploads/default/optimized/m_1920.webp",
        )
      banner =
        build_banner(
          image_url: nil,
          upload_id: desktop.id,
          mobile_upload_id: mobile.id,
        )
      banner.save!

      expect(banner.variant_srcset(mobile: false)).to be_nil
      expect(banner.variant_srcset(mobile: true)).to include(
        "/uploads/default/optimized/m_960.webp 960w",
      )
    end
  end

  describe ".enabled_now" do
    it "filters disabled and out-of-window banners" do
      visible = described_class.create!(build_banner.attributes)
      described_class.create!(build_banner(enabled: false).attributes)
      described_class.create!(build_banner(starts_at: 1.hour.from_now).attributes)
      described_class.create!(build_banner(ends_at: 1.hour.ago).attributes)

      expect(described_class.enabled_now).to contain_exactly(visible)
    end

    it "uses an inclusive start, exclusive end, and supports open schedules" do
      freeze_time do
        now = Time.current
        starts_now =
          described_class.create!(
            build_banner(title: "Starts now", starts_at: now, ends_at: 1.hour.from_now).attributes,
          )
        open_start =
          described_class.create!(
            build_banner(title: "No end", starts_at: 1.hour.ago, ends_at: nil).attributes,
          )
        open_end =
          described_class.create!(
            build_banner(title: "No start", starts_at: nil, ends_at: 1.hour.from_now).attributes,
          )
        described_class.create!(
          build_banner(title: "Ends now", starts_at: 1.hour.ago, ends_at: now).attributes,
        )

        expect(described_class.enabled_now).to contain_exactly(starts_now, open_start, open_end)
      end
    end
  end

  describe ".lock_for_reorder!" do
    it "takes a table lock that excludes concurrent writers" do
      connection = described_class.connection
      quoted_table_name = connection.quote_table_name(described_class.table_name)

      connection
        .expects(:execute)
        .with("LOCK TABLE #{quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
        .once

      described_class.lock_for_reorder!
    end
  end

  describe ".for_route" do
    it "returns all-page and route-specific banners as an ordered relation" do
      all_pages = described_class.create!(build_banner(position: 2).attributes)
      discovery =
        described_class.create!(build_banner(page_scope: "discovery", position: 1).attributes)
      topic = described_class.create!(build_banner(page_scope: "topic", position: 0).attributes)

      expect(described_class.for_route(route_name: "discovery.top").pluck(:id)).to eq(
        [discovery.id, all_pages.id],
      )
      expect(described_class.for_route(route_name: "topic.fromParams").pluck(:id)).to eq(
        [topic.id, all_pages.id],
      )
    end

    it "treats category scope as a public page target" do
      all_pages = described_class.create!(build_banner(page_scope: "all").attributes)
      category_banner =
        described_class.create!(build_banner(page_scope: "category").attributes)

      expect(described_class.for_route(route_name: "category").pluck(:id)).to eq(
        [all_pages.id, category_banner.id],
      )
      expect(described_class.for_route(route_name: "discovery.category").pluck(:id)).to eq(
        [all_pages.id, category_banner.id],
      )
    end

    it "treats the homepage as also a topic-list page" do
      home_banner = described_class.create!(build_banner(page_scope: "home").attributes)
      discovery_banner =
        described_class.create!(build_banner(page_scope: "discovery").attributes)

      # The homepage (Latest) is a topic-list page too, so a `home` request must
      # include discovery banners alongside home banners.
      expect(described_class.for_route(route_name: "home").pluck(:id)).to eq(
        [home_banner.id, discovery_banner.id],
      )
      expect(described_class.for_route(route_name: "discovery").pluck(:id)).to eq(
        [discovery_banner.id],
      )
    end

    it "treats the categories index as a category page" do
      category_banner =
        described_class.create!(build_banner(page_scope: "category").attributes)

      expect(described_class.for_route(route_name: "discovery.categories").pluck(:id)).to eq(
        [category_banner.id],
      )
    end

    it "treats the subcategories index as a category page" do
      category_banner =
        described_class.create!(build_banner(page_scope: "category").attributes)

      expect(described_class.for_route(route_name: "discovery.subcategories").pluck(:id)).to eq(
        [category_banner.id],
      )
    end

    it "limits an explicit all route to all-page banners" do
      all_pages = described_class.create!(build_banner(page_scope: "all").attributes)
      described_class.create!(build_banner(page_scope: "topic").attributes)

      expect(described_class.for_route(route_name: "all").pluck(:id)).to eq([all_pages.id])
    end
  end
end
