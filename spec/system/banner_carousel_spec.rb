# frozen_string_literal: true

RSpec.describe "Banner carousel layout" do
  fab!(:user)
  fab!(:desktop_upload) do
    Fabricate(:image_upload, width: 1_200, height: 260, color: "skyblue")
  end
  fab!(:mobile_upload) do
    Fabricate(:image_upload, width: 390, height: 180, color: "coral")
  end
  fab!(:banner) do
    Fabricate(
      :banner_carousel_banner,
      upload_id: desktop_upload.id,
      mobile_upload_id: mobile_upload.id,
      page_scope: "all",
    )
  end

  before do
    enable_current_plugin
    SiteSetting.navigation_menu = "sidebar"
    sign_in(user)
  end

  def expect_carousel_layout(expected_image_path)
    expect(page).to have_css(".dbc-banner-carousel", count: 1)

    layout =
      page.evaluate_script(<<~JS)
        (() => {
          const carousel = document.querySelector(".dbc-banner-carousel");
          const viewport = carousel.querySelector(".dbc-banner-carousel__viewport");
          const image = carousel.querySelector(".dbc-banner-carousel__image");
          const header = document.querySelector(".d-header-wrap");
          const main = document.querySelector("#main-outlet-wrapper");
          const rect = carousel.getBoundingClientRect();
          const viewportRect = viewport.getBoundingClientRect();
          const imageRect = image.getBoundingClientRect();
          const headerRect = header.getBoundingClientRect();
          const mainRect = main.getBoundingClientRect();
          const style = getComputedStyle(carousel);

          return {
            insideMain: Boolean(carousel.closest("#main-outlet-wrapper")),
            beforeMain: Boolean(
              carousel.compareDocumentPosition(main) & Node.DOCUMENT_POSITION_FOLLOWING
            ),
            left: rect.left,
            right: rect.right,
            top: rect.top,
            viewportLeft: viewportRect.left,
            viewportRight: viewportRect.right,
            imageLeft: imageRect.left,
            imageRight: imageRect.right,
            headerBottom: headerRect.bottom,
            mainLeft: mainRect.left,
            mainRight: mainRect.right,
            borderWidth: parseFloat(style.borderLeftWidth) || 0,
            marginLeft: parseFloat(style.marginLeft),
            marginRight: parseFloat(style.marginRight),
            viewportWidth: document.documentElement.clientWidth,
            scrollWidth: document.documentElement.scrollWidth,
            imagePath: new URL(
              image.currentSrc
            ).pathname,
          };
        })()
      JS

    expect(layout["insideMain"]).to eq(false)
    expect(layout["beforeMain"]).to eq(true)

    gap = layout["top"] - layout["headerBottom"]
    expect(gap).to be > 0
    expect(gap).to be <= 16
    expect(layout["scrollWidth"]).to eq(layout["viewportWidth"])
    expect(layout["imagePath"]).to eq(expected_image_path)

    layout
  end

  def expect_desktop_column_alignment(layout)
    # The card's outer box lines up with the content column; everything
    # inside is inset by the card border.
    expect(layout["left"]).to be_within(0.5).of(layout["mainLeft"])
    expect(layout["right"]).to be_within(0.5).of(layout["mainRight"])
    expect(layout["viewportLeft"]).to be_within(0.5).of(layout["mainLeft"] + layout["borderWidth"])
    expect(layout["viewportRight"]).to be_within(0.5).of(layout["mainRight"] - layout["borderWidth"])
    expect(layout["imageLeft"]).to be_within(0.5).of(layout["mainLeft"] + layout["borderWidth"])
    expect(layout["imageRight"]).to be_within(0.5).of(layout["mainRight"] - layout["borderWidth"])
  end

  def expect_mobile_gutter(layout)
    # Mobile view keeps the card clear of the viewport edges instead of
    # spanning them edge to edge.
    expect(layout["marginLeft"]).to be > 0
    expect(layout["marginRight"]).to be > 0
    expect(layout["left"]).to be_within(0.5).of(layout["marginLeft"])
    expect(layout["right"]).to be_within(0.5).of(layout["viewportWidth"] - layout["marginRight"])
  end

  it "renders once outside the desktop sidebar layout" do
    visit "/"

    expect(page).to have_css("body.has-sidebar-page")
    layout = expect_carousel_layout(URI.parse(desktop_upload.url).path)
    expect_desktop_column_alignment(layout)
    expect(layout["left"]).to be > 0.5
    screenshot_marker(label: "banner-carousel-desktop", only: :desktop)
  end

  it "renders once outside the mobile layout and selects the mobile image", mobile: true do
    visit "/"

    page.execute_script('document.body.classList.add("has-sidebar-page")')
    layout = expect_carousel_layout(URI.parse(mobile_upload.url).path)
    expect_mobile_gutter(layout)
    screenshot_marker(label: "banner-carousel-mobile", only: :mobile)
  end

  it "keeps side gutters in the narrow-desktop range where the sidebar hides" do
    visit "/"
    expect(page).to have_css(".dbc-banner-carousel")

    resize_window(width: 700, height: 900) do
      sleep 0.2
      layout =
        page.evaluate_script(<<~JS)
          (() => {
            const carousel = document.querySelector(".dbc-banner-carousel");
            const rect = carousel.getBoundingClientRect();
            const style = getComputedStyle(carousel);
            return {
              left: rect.left,
              rightGap:
                document.documentElement.clientWidth - rect.right,
              marginLeft: parseFloat(style.marginLeft),
              marginRight: parseFloat(style.marginRight),
              overflow:
                document.documentElement.scrollWidth >
                document.documentElement.clientWidth,
            };
          })()
        JS

      # Between the mobile breakpoint (40rem) and the desktop one (48rem) the
      # sidebar is hidden and Discourse drops `has-sidebar-page`, but the card
      # must still keep clear of the viewport edges.
      expect(layout["overflow"]).to eq(false)
      expect(layout["marginLeft"]).to be > 0
      expect(layout["marginRight"]).to be > 0
      expect(layout["left"]).to be_within(0.5).of(layout["marginLeft"])
      expect(layout["rightGap"]).to be_within(0.5).of(layout["marginRight"])
    end
  end
end
