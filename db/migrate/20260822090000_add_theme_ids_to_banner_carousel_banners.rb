# frozen_string_literal: true

class AddThemeIdsToBannerCarouselBanners < ActiveRecord::Migration[8.0]
  def up
    # Empty array means "every theme"; otherwise the banner is restricted to
    # the listed themes.id values. Theme scoping is resolved client-side from
    # the active interface theme, so a plain column (no FK) keeps the write
    # path free of cross-table coupling; integrity is enforced by the model.
    add_column :banner_carousel_banners, :theme_ids, :integer, array: true, default: []
    change_column_default :banner_carousel_banners, :theme_ids, []

    add_index :banner_carousel_banners, :theme_ids, using: "gin"
  end

  def down
    remove_index :banner_carousel_banners, :theme_ids
    remove_column :banner_carousel_banners, :theme_ids
  end
end
