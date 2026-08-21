import { find, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { resetBannerPreload } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

acceptance("Banner carousel application outlet", function (needs) {
  let requestedScopes;

  needs.settings({ default_homepage: "latest" });

  needs.hooks.beforeEach(() => {
    requestedScopes = [];
    // The preload cache is module-level state shared across tests; each test
    // boots the app fresh and must preload again.
    resetBannerPreload();
  });

  needs.pretender((server, helper) => {
    server.get("/banner-carousel/banners.json", (request) => {
      const pageScope = request.queryParams.route;
      requestedScopes.push(pageScope || "preload");

      const banner = {
        id: pageScope === "home" ? 1 : 2,
        title:
          pageScope === "home"
            ? "Homepage banner"
            : pageScope === "discovery"
              ? "Discovery banner"
              : "Preloaded banner",
        alt_text: "",
        blank_image: true,
        page_scope: pageScope || "all",
      };
      return helper.response({ banners: [banner] });
    });
  });

  test("preloads all banners at boot and renders from cache without a route request", async function (assert) {
    await visit("/");

    assert.deepEqual(requestedScopes, ["preload"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Preloaded banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "the application outlet stays outside the sidebar/content grid"
    );

    await visit("/top");

    assert.deepEqual(requestedScopes, ["preload", "discovery"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "route changes do not move the carousel into the main layout"
    );
  });

  test("renders the preloaded banner while previewing a theme on latest", async function (assert) {
    await visit("/latest?preview_theme_id=15");

    assert.deepEqual(requestedScopes, ["preload"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Preloaded banner");
  });
});
