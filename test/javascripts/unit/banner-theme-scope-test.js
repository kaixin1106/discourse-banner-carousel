import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import {
  activeThemeId,
  matchesThemeScope,
} from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-theme-scope";

function setThemeMeta(content) {
  document
    .querySelectorAll("meta[name='discourse_theme_id']")
    .forEach((element) => element.remove());
  if (content === undefined) {
    return;
  }
  const meta = document.createElement("meta");
  meta.name = "discourse_theme_id";
  meta.content = content;
  document.head.appendChild(meta);
}

module("Unit | BannerCarousel | banner-theme-scope", function (hooks) {
  setupTest(hooks);

  hooks.afterEach(function () {
    setThemeMeta(undefined);
  });

  test("matchesThemeScope treats an empty or missing list as every theme", function (assert) {
    assert.true(matchesThemeScope({ theme_ids: [] }, 5));
    assert.true(matchesThemeScope({ theme_ids: null }, 5));
    assert.true(matchesThemeScope({}, 5));
    // An unknown active theme still shows unrestricted banners.
    assert.true(matchesThemeScope({ theme_ids: [] }, undefined));
  });

  test("matchesThemeScope restricts banners to the listed themes", function (assert) {
    const banner = { theme_ids: [3, 7] };

    assert.true(matchesThemeScope(banner, 3));
    assert.true(
      matchesThemeScope(banner, "7"),
      "string ids compare numerically"
    );
    assert.false(matchesThemeScope(banner, 4));
    // Without a resolvable theme, restricted banners stay hidden because the
    // restriction can never be confirmed.
    assert.false(matchesThemeScope(banner, undefined));
  });

  test("activeThemeId reads the discourse_theme_id meta tag", function (assert) {
    setThemeMeta("15");
    assert.strictEqual(activeThemeId(), 15);

    setThemeMeta("");
    assert.strictEqual(activeThemeId(), undefined);
  });
});
