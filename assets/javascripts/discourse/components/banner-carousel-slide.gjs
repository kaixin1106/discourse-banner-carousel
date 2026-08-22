import { or } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";

// Declares the carousel's real layout width to the browser so srcset picks
// the smallest sufficient variant: full width minus the card's side margins
// on narrow viewports, capped at the card's maximum width otherwise.
export const IMAGE_SIZES =
  "(max-width: 47.999rem) calc(100vw - 1.5rem), min(100vw, 69.5rem)";

export default <template>
  <div
    class="dbc-banner-carousel__slide"
    role="group"
    aria-roledescription="slide"
    aria-label={{i18n
      "discourse_banner_carousel.slide_position"
      number=@number
      total=@total
    }}
  >
    {{#if @banner.blank_image}}
      <div
        class="dbc-banner-carousel__placeholder"
        role={{if @banner.alt_text "img" "presentation"}}
        aria-label={{@banner.alt_text}}
        aria-hidden={{if @banner.alt_text "false" "true"}}
      ></div>
    {{else if @banner.image_url}}
      <picture>
        {{#if @banner.mobile_image_url}}
          <source
            media="(max-width: 47.999rem)"
            srcset={{or @banner.mobile_image_srcset @banner.mobile_image_url}}
            sizes={{IMAGE_SIZES}}
          />
        {{/if}}
        <img
          class="dbc-banner-carousel__image"
          src={{@banner.image_url}}
          srcset={{@banner.image_srcset}}
          sizes={{if @banner.image_srcset IMAGE_SIZES}}
          alt={{@banner.alt_text}}
          width={{@banner.image_width}}
          height={{@banner.image_height}}
          decoding="async"
        />
      </picture>
    {{else}}
      <div class="dbc-banner-carousel__placeholder" aria-hidden="true"></div>
    {{/if}}

    {{#if (or @banner.title @banner.subtitle)}}
      <div class="dbc-banner-carousel__copy">
        {{#if @banner.title}}
          <p class="dbc-banner-carousel__title">{{@banner.title}}</p>
        {{/if}}
        {{#if @banner.subtitle}}
          <p class="dbc-banner-carousel__subtitle">{{@banner.subtitle}}</p>
        {{/if}}
      </div>
    {{/if}}
  </div>
</template>
