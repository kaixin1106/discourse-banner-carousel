import { module, test } from "qunit";
import { routeScopeFor } from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel";

module("Unit | BannerCarousel | routeScopeFor", function () {
  test("maps the supported route families", function (assert) {
    assert.strictEqual(
      routeScopeFor("discovery.latest", "latest", "/"),
      "home"
    );
    assert.strictEqual(
      routeScopeFor("discovery.latest", "latest", "/latest"),
      "discovery"
    );
    assert.strictEqual(
      routeScopeFor(
        "discovery.latest",
        "latest",
        "/latest?preview_theme_id=15"
      ),
      "discovery"
    );
    assert.strictEqual(
      routeScopeFor("discovery.index", "latest", "/?welcome=true#banner"),
      "home"
    );
    assert.strictEqual(routeScopeFor("discovery.top", "latest"), "discovery");
    assert.strictEqual(routeScopeFor("discovery.top", "top", "/"), "home");
    assert.strictEqual(
      routeScopeFor("discovery.top", "top", "/top"),
      "discovery"
    );
    assert.strictEqual(
      routeScopeFor("discovery.categories", "latest"),
      "category"
    );
    assert.strictEqual(
      routeScopeFor("discovery.categories", "categories", "/"),
      "home"
    );
    assert.strictEqual(
      routeScopeFor("discovery.categories", "categories", "/categories"),
      "category"
    );
    assert.strictEqual(
      routeScopeFor("discovery.subcategories", "latest"),
      "category"
    );
    assert.strictEqual(
      routeScopeFor("discovery.latest-category", "latest"),
      "category"
    );
    assert.strictEqual(routeScopeFor("category.show", "latest"), "category");
    assert.strictEqual(routeScopeFor("topic", "latest"), "topic");
    assert.strictEqual(routeScopeFor("topic.fromParams", "latest"), "topic");
    assert.strictEqual(routeScopeFor("", "latest"), "all");
    assert.strictEqual(routeScopeFor("user.profile", "latest"), "all");
  });
});
