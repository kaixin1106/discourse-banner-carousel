import { find, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { resetBannerPreload } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

acceptance("Banner carousel application outlet", function (needs) {
  let requestCount;

  needs.settings({ default_homepage: "latest" });

  needs.hooks.beforeEach(() => {
    requestCount = 0;
    // The preload cache is module-level state shared across tests; each test
    // boots the app fresh and must preload again.
    resetBannerPreload();
  });

  needs.pretender((server, helper) => {
    // The endpoint serves the full active list; the carousel scopes locally,
    // so one boot request covers every route the visitor can navigate to.
    server.get("/banner-carousel/banners.json", (request) => {
      requestCount += 1;

      return helper.response({
        banners: [
          {
            id: 1,
            title: "Homepage banner",
            alt_text: "",
            blank_image: true,
            page_scope: "home",
          },
          {
            id: 2,
            title: "Discovery banner",
            alt_text: "",
            blank_image: true,
            page_scope: "discovery",
          },
          {
            id: 3,
            title: "Site-wide banner",
            alt_text: "",
            blank_image: true,
            page_scope: "all",
          },
        ],
        digest: `digest-${requestCount}`,
      });
    });
  });

  test("preloads the full active list at boot and switches routes without refetching", async function (assert) {
    await visit("/");

    assert.strictEqual(requestCount, 1, "boot fires exactly one preload request");
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Homepage banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "the application outlet stays outside the sidebar/content grid"
    );

    await visit("/top");

    assert.strictEqual(
      requestCount,
      1,
      "navigating re-filters the loaded list locally"
    );
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "route changes do not move the carousel into the main layout"
    );
  });

  test("renders the discovery banner while previewing a theme on latest", async function (assert) {
    await visit("/latest?preview_theme_id=15");

    assert.strictEqual(requestCount, 1);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
  });
});
