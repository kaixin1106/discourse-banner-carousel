# frozen_string_literal: true

require "enum_site_setting"

module BannerCarousel
  class AnimationModeSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[overlay slide fade zoom none].map do |value|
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
      @values ||= %w[gentle smooth snappy expo back linear].map do |value|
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

  class ControlsPositionSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[overlay below].map do |value|
        {
          name: "discourse_banner_carousel.controls_positions.#{value}",
          value: value,
        }
      end
    end

    def self.translate_names?
      true
    end
  end

  class CopyStyleSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[bar scrim].map do |value|
        {
          name: "discourse_banner_carousel.copy_styles.#{value}",
          value: value,
        }
      end
    end

    def self.translate_names?
      true
    end
  end

  class CopyPositionSetting < EnumSiteSetting
    def self.valid_value?(value)
      values.any? { |option| option[:value] == value }
    end

    def self.values
      @values ||= %w[bottom_left center bottom_center].map do |value|
        {
          name: "discourse_banner_carousel.copy_positions.#{value}",
          value: value,
        }
      end
    end

    def self.translate_names?
      true
    end
  end
end
