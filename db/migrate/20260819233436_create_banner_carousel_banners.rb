# frozen_string_literal: true

class CreateBannerCarouselBanners < ActiveRecord::Migration[8.0]
  def up
    create_table :banner_carousel_banners do |t|
      t.string :title, null: false, limit: 200
      t.text :subtitle
      t.string :image_url, limit: 2_000
      t.string :mobile_image_url, limit: 2_000
      t.string :target_url, limit: 2_000
      t.string :alt_text, null: false, default: "", limit: 500
      t.string :page_scope, null: false, default: "all"
      t.boolean :enabled, null: false, default: true
      t.boolean :blank_image, null: false, default: false
      t.integer :position, null: false, default: 0
      t.datetime :starts_at
      t.datetime :ends_at
      # uploads.id and users.id are still 32-bit integers in the supported
      # Discourse schema, so keep these references type-compatible.
      t.integer :upload_id
      t.integer :mobile_upload_id
      t.integer :created_by_id
      t.timestamps null: false
    end

    add_index :banner_carousel_banners, %i[enabled position]
    add_index :banner_carousel_banners, :page_scope
    add_index :banner_carousel_banners, :starts_at
    add_index :banner_carousel_banners, :ends_at
    add_index :banner_carousel_banners, :created_by_id
    add_index :banner_carousel_banners, :upload_id
    add_index :banner_carousel_banners, :mobile_upload_id

    add_foreign_key :banner_carousel_banners,
                    :uploads,
                    column: :upload_id,
                    on_delete: :nullify
    add_foreign_key :banner_carousel_banners,
                    :uploads,
                    column: :mobile_upload_id,
                    on_delete: :nullify
    add_foreign_key :banner_carousel_banners,
                    :users,
                    column: :created_by_id,
                    on_delete: :nullify
  end

  def down
    execute <<~SQL
      DELETE FROM upload_references
      WHERE target_type = 'BannerCarousel::Banner'
    SQL
    drop_table :banner_carousel_banners
  end
end
