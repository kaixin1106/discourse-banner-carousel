# frozen_string_literal: true

require "enum_site_setting"

module BannerCarousel
  class AnimationModeSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[overlay slide].map do |value|
        {
          name: "discourse_banner_carousel.animation_modes.#{value}",
          value: value,
        }
      end
    end

    def self.translate_names?
      true
    end
  end

  class AnimationEasingSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[gentle smooth snappy linear].map do |value|
        {
          name: "discourse_banner_carousel.animation_easings.#{value}",
          value: value,
        }
      end
    end

    def self.translate_names?
      true
    end
  end
end
