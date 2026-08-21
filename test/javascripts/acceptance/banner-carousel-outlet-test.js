import { find, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

acceptance("Banner carousel application outlet", function (needs) {
  let requestedScopes;

  needs.settings({ default_homepage: "latest" });

  needs.hooks.beforeEach(() => {
    requestedScopes = [];
  });

  needs.pretender((server, helper) => {
    server.get("/banner-carousel/banners.json", (request) => {
      const pageScope = request.queryParams.route;
      requestedScopes.push(pageScope);

      return helper.response({
        banners: [
          {
            id: pageScope === "home" ? 1 : 2,
            title:
              pageScope === "home" ? "Homepage banner" : "Discovery banner",
            alt_text: "",
            blank_image: true,
            page_scope: pageScope,
          },
        ],
      });
    });
  });

  test("renders once outside the sidebar layout across route changes", async function (assert) {
    await visit("/");

    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Homepage banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "the application outlet stays outside the sidebar/content grid"
    );

    await visit("/top");

    assert.deepEqual(requestedScopes, ["home", "discovery"]);

    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
    assert.strictEqual(
      find(".dbc-banner-carousel").closest("#main-outlet-wrapper"),
      null,
      "route changes do not move the carousel into the main layout"
    );
  });

  test("renders discovery banners while previewing a theme on latest", async function (assert) {
    await visit("/latest?preview_theme_id=15");

    assert.deepEqual(requestedScopes, ["discovery"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
  });
});
