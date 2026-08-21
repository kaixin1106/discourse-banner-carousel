# frozen_string_literal: true

class MakeBannerCarouselBannerTitleOptional < ActiveRecord::Migration[8.0]
  def up
    change_column_null :banner_carousel_banners, :title, true
  end

  def down
    execute <<~SQL
      UPDATE banner_carousel_banners
      SET title = ''
      WHERE title IS NULL
    SQL

    change_column_null :banner_carousel_banners, :title, false
  end
end
