import { hash } from "@ember/helper";
import { render } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import BannerCarouselSlide, {
  IMAGE_SIZES,
} from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel-slide";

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
      .hasAttribute("src", "https://cdn.example.test/desktop.png")
      .hasAttribute("decoding", "async");
    assert
      .dom(".dbc-banner-carousel__slide source")
      .hasAttribute("srcset", "https://cdn.example.test/mobile.png");
  });

  test("exposes generated variants through srcset and layout sizes", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            image_url="https://cdn.example.test/desktop.webp"
            image_srcset="https://cdn.example.test/960w.webp 960w, https://cdn.example.test/1920w.webp 1920w"
            mobile_image_url="https://cdn.example.test/mobile.webp"
            mobile_image_srcset="https://cdn.example.test/mobile-960w.webp 960w"
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__image")
      .hasAttribute(
        "srcset",
        "https://cdn.example.test/960w.webp 960w, https://cdn.example.test/1920w.webp 1920w",
      )
      .hasAttribute("sizes", IMAGE_SIZES);
    assert
      .dom(".dbc-banner-carousel__slide source")
      .hasAttribute(
        "srcset",
        "https://cdn.example.test/mobile-960w.webp 960w",
      )
      .hasAttribute("sizes", IMAGE_SIZES);
  });

  test("omits srcset and sizes when no variants exist", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash image_url="https://cdn.example.test/original.png"}}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__image")
      .doesNotHaveAttribute("srcset")
      .doesNotHaveAttribute("sizes");
  });

  test("passes intrinsic dimensions through to the image", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            alt_text="Sized"
            image_url="https://cdn.example.test/desktop.png"
            image_width=1200
            image_height=400
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__image")
      .hasAttribute("width", "1200")
      .hasAttribute("height", "400");
  });

  test("omits dimension attributes when the banner has none", async function (assert) {
    await render(
      <template>
        <BannerCarouselSlide
          @banner={{hash
            alt_text="Unsized"
            image_url="https://cdn.example.test/external.png"
          }}
          @number={{1}}
          @total={{1}}
        />
      </template>
    );

    assert
      .dom(".dbc-banner-carousel__image")
      .doesNotHaveAttribute("width")
      .doesNotHaveAttribute("height");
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
