import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import {
  preloadBannerImages,
  resetBannerPreload,
  takePreloadedBanners,
  whenPreloadListReady,
} from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

module("Unit | BannerCarousel | banner-preload", function (hooks) {
  setupTest(hooks);

  hooks.beforeEach(function () {
    resetBannerPreload();
    this.imageUrls = [];

    const imageUrls = this.imageUrls;
    const OriginalImage = window.Image;
    this.originalImage = OriginalImage;

    window.Image = class {
      set src(url) {
        imageUrls.push(url);
        // Resolve on the next tick so the promise flow is async like a real
        // image fetch.
        setTimeout(() => this.onload?.(), 0);
      }
    };
  });

  hooks.afterEach(function () {
    window.Image = this.originalImage;
    resetBannerPreload();
  });

  test("fetches with preload=1, preloads every image once, and caches banners", async function (assert) {
    pretender.get("/banner-carousel/banners.json", (request) => {
      assert.strictEqual(request.queryParams.preload, "1");
      return response({
        banners: [
          { id: 1, image_url: "/img/1.jpg", mobile_image_url: "/img/1m.jpg" },
          { id: 2, image_url: "/img/2.jpg", mobile_image_url: "/img/1m.jpg" },
          { id: 3, blank_image: true, image_url: "/img/skipped.jpg" },
        ],
      });
    });

    await preloadBannerImages();

    assert.deepEqual(
      this.imageUrls,
      ["/img/1.jpg", "/img/1m.jpg", "/img/2.jpg"],
      "desktop and mobile images are preloaded, duplicates and blank banners are skipped"
    );
    assert.deepEqual(
      takePreloadedBanners().map((banner) => banner.id),
      [1, 2, 3]
    );
    assert.strictEqual(
      takePreloadedBanners(),
      null,
      "the cache is consumed exactly once"
    );
  });

  test("caches the banner list before the images finish loading", async function (assert) {
    // A hung image server must not delay the list: it becomes available to
    // the carousel before any image has finished loading.
    const OriginalImage = window.Image;
    window.Image = class {
      set src(url) {
        // Never fires onload or onerror.
      }
    };

    try {
      pretender.get("/banner-carousel/banners.json", () =>
        response({ banners: [{ id: 1, image_url: "/img/1.jpg" }] })
      );

      preloadBannerImages();
      await whenPreloadListReady();

      assert.deepEqual(
        takePreloadedBanners().map((banner) => banner.id),
        [1]
      );
      assert.strictEqual(
        takePreloadedBanners(),
        null,
        "the cache is consumed exactly once"
      );
    } finally {
      window.Image = OriginalImage;
      resetBannerPreload();
    }
  });

  test("whenPreloadListReady resolves immediately when no preload ran", async function (assert) {
    await whenPreloadListReady();

    assert.strictEqual(takePreloadedBanners(), null);
    assert.strictEqual(
      takePreloadedBanners(),
      null,
      "waiting without a preload consumes nothing"
    );
  });

  test("fails open when the preload request errors", async function (assert) {
    pretender.get("/banner-carousel/banners.json", () => response(500, {}));

    await preloadBannerImages();

    assert.strictEqual(
      takePreloadedBanners(),
      null,
      "no cache is left behind after a failed preload"
    );
  });

  test("reuses the in-flight preload instead of fetching twice", async function (assert) {
    let requestCount = 0;
    pretender.get("/banner-carousel/banners.json", () => {
      requestCount += 1;
      return response({ banners: [] });
    });

    await Promise.all([preloadBannerImages(), preloadBannerImages()]);

    assert.strictEqual(requestCount, 1, "the second call reuses the first request");
  });
});
