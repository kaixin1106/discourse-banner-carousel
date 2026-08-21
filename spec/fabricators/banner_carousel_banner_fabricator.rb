# frozen_string_literal: true

Fabricator(:banner_carousel_banner, from: BannerCarousel::Banner) do
  title { sequence(:banner_title) { |number| "Banner #{number}" } }
  image_url "https://cdn.example.test/banner.png"
  page_scope "all"
  enabled true
  blank_image false
  position 0
end
