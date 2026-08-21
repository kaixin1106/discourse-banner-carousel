import { hash } from "@ember/helper";
import { render } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import BannerCarouselSlide from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel-slide";

module("Integration | Component | BannerCarouselSlide", function (hooks) {
  setupRenderingTest(hooks);

  test("renders a responsive desktop/mobile image pair", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            title="A banner"
            alt_text="A useful description"
            image_url="https://cdn.example.test/desktop.png"
            mobile_image_url="https://cdn.example.test/mobile.png"
          }}
          @number={{1}}
          @total={{2}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__image")
      .hasAttribute("src", "https://cdn.example.test/desktop.png");
    assert
      .dom(".dbc-banner-carousel__slide source")
      .hasAttribute("srcset", "https://cdn.example.test/mobile.png");
  });

  test("does not render a copy overlay for an image-only banner", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            title=""
            subtitle=""
            alt_text="A useful description"
            image_url="https://cdn.example.test/image-only.png"
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert.dom(".dbc-banner-carousel__image").exists();
    assert.dom(".dbc-banner-carousel__copy").doesNotExist();
    assert.dom(".dbc-banner-carousel__title").doesNotExist();
  });

  test("renders the copy overlay when only a subtitle is present", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            title=""
            subtitle="Subtitle only"
            alt_text=""
            image_url="https://cdn.example.test/subtitle.png"
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert.dom(".dbc-banner-carousel__copy").exists();
    assert.dom(".dbc-banner-carousel__title").doesNotExist();
    assert.dom(".dbc-banner-carousel__subtitle").hasText("Subtitle only");
  });

  test("renders an accessible blank-image placeholder", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            title="Text-only banner"
            alt_text="Text-only alternative"
            blank_image=true
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__placeholder")
      .hasAttribute("role", "img")
      .hasAttribute("aria-label", "Text-only alternative");
  });

  test("hides an intentionally unnamed placeholder from assistive technology", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash title="Text-only banner" blank_image=true}}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__placeholder")
      .hasAttribute("role", "presentation")
      .hasAttribute("aria-hidden", "true");
  });
});
