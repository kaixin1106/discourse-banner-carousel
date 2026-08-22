import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import {
  MOBILE_MEDIA_QUERY,
  preloadBannerImages,
  resetBannerPreload,
  routeScopeFromLocation,
  takePreloadedBanners,
  visibleImageUrls,
  warmImageUrl,
  whenPreloadListReady,
} from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

const SCOPED_BANNERS = [
  {
    id: 1,
    page_scope: "home",
    image_url: "/img/home.jpg",
    mobile_image_url: "/img/home-m.jpg",
  },
  {
    id: 2,
    page_scope: "discovery",
    image_url: "/img/discovery.jpg",
    mobile_image_url: "/img/discovery-m.jpg",
  },
  {
    id: 3,
    page_scope: "topic",
    image_url: "/img/topic.jpg",
    mobile_image_url: "/img/topic-m.jpg",
  },
  {
    id: 4,
    page_scope: "all",
    image_url: "/img/all.jpg",
    mobile_image_url: "/img/all-m.jpg",
  },
  {
    id: 5,
    page_scope: "home",
    blank_image: true,
    image_url: "/img/skipped.jpg",
  },
];

module("Unit | BannerCarousel | banner-preload", function (hooks) {
  setupTest(hooks);

  hooks.beforeEach(function () {
    resetBannerPreload();
    this.imageUrls = [];
    this.priorities = [];

    const imageUrls = this.imageUrls;
    const priorities = this.priorities;
    const OriginalImage = window.Image;
    this.originalImage = OriginalImage;

    window.Image = class {
      fetchPriority;
      set src(url) {
        priorities.push(this.fetchPriority);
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

  test("fetches with preload=1 and caches the full list for the carousel", async function (assert) {
    pretender.get("/banner-carousel/banners.json", (request) => {
      assert.strictEqual(request.queryParams.preload, "1");
      return response({ banners: [{ id: 1, image_url: "/img/all.jpg" }] });
    });

    await preloadBannerImages();

    assert.deepEqual(
      takePreloadedBanners().map((banner) => banner.id),
      [1]
    );
    assert.strictEqual(
      takePreloadedBanners(),
      null,
      "the cache is consumed exactly once"
    );
  });

  test("preloads only images visible on the entry route and device variant", async function (assert) {
    // The QUnit runner boots on "/" with a desktop-sized viewport.
    pretender.get("/banner-carousel/banners.json", () =>
      response({ banners: SCOPED_BANNERS })
    );

    await preloadBannerImages();

    assert.deepEqual(
      this.imageUrls,
      ["/img/home.jpg", "/img/discovery.jpg"],
      "the entry slide warms at high priority and only the NEXT slide follows; topic and later banners load lazily"
    );
    assert.deepEqual(
      this.priorities,
      ["high", undefined],
      "the first visible slide warms at high priority, the next one lazily"
    );
    assert.deepEqual(
      takePreloadedBanners().map((banner) => banner.id),
      [1, 2, 3, 4, 5],
      "the full list is still cached for the carousel's local filtering"
    );
    assert.strictEqual(takePreloadedBanners(), null);
  });

  test("skips speculative warm-up entirely for data-saver users", async function (assert) {
    const originalConnection = navigator.connection;
    Object.defineProperty(navigator, "connection", {
      configurable: true,
      value: { saveData: true },
    });

    try {
      pretender.get("/banner-carousel/banners.json", () =>
        response({ banners: SCOPED_BANNERS })
      );

      await preloadBannerImages();

      assert.deepEqual(
        this.imageUrls,
        [],
        "saveData users download images only when a slide actually renders"
      );
    } finally {
      if (originalConnection === undefined) {
        delete navigator.connection;
      } else {
        Object.defineProperty(navigator, "connection", {
          configurable: true,
          value: originalConnection,
        });
      }
    }
  });

  test("warmImageUrl fetches each URL once and ignores empty input", async function (assert) {
    await warmImageUrl("/img/warm.jpg");
    await warmImageUrl("/img/warm.jpg");
    await warmImageUrl(undefined);

    assert.deepEqual(
      this.imageUrls,
      ["/img/warm.jpg"],
      "repeat warm calls collapse into a single fetch"
    );
  });

  test("mobile viewports warm the mobile variant, falling back to desktop", async function (assert) {
    const originalMatchMedia = window.matchMedia;
    window.matchMedia = (query) => ({
      matches: query === MOBILE_MEDIA_QUERY,
    });

    try {
      pretender.get("/banner-carousel/banners.json", () =>
        response({
          banners: [
            SCOPED_BANNERS[3],
            {
              id: 9,
              page_scope: "all",
              image_url: "/img/fallback.jpg",
              mobile_image_url: null,
            },
          ],
        })
      );

      await preloadBannerImages();

      assert.deepEqual(
        this.imageUrls,
        ["/img/all-m.jpg", "/img/fallback.jpg"],
        "the mobile source URL is warmed, falling back to the desktop URL without a variant"
      );
    } finally {
      window.matchMedia = originalMatchMedia;
    }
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
    assert.deepEqual(this.imageUrls, [], "no images are warmed either");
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

  test("routeScopeFromLocation maps URL paths to carousel scopes", function (assert) {
    assert.strictEqual(routeScopeFromLocation("/"), "home");
    assert.strictEqual(routeScopeFromLocation(""), "home");
    assert.strictEqual(routeScopeFromLocation("/t/slug/42"), "topic");
    assert.strictEqual(routeScopeFromLocation("/c/feature/31"), "category");
    assert.strictEqual(routeScopeFromLocation("/categories"), "category");
    assert.strictEqual(routeScopeFromLocation("/latest"), "discovery");
    assert.strictEqual(routeScopeFromLocation("/top?period=all"), "discovery");
    assert.strictEqual(routeScopeFromLocation("/u/codinghorror"), "all");
  });

  test("visibleImageUrls mirrors the carousel's route matching", function (assert) {
    const banners = [
      { id: 1, page_scope: "all", image_url: "/a.jpg" },
      { id: 2, page_scope: "home", image_url: "/h.jpg" },
      { id: 3, page_scope: "discovery", image_url: "/d.jpg" },
      { id: 4, page_scope: "topic", image_url: "/t.jpg" },
      { id: 5, page_scope: "category", image_url: "/c.jpg" },
      { id: 6, blank_image: true, image_url: "/blank.jpg" },
    ];

    assert.deepEqual(
      visibleImageUrls(banners, "home", false),
      ["/a.jpg", "/h.jpg", "/d.jpg"],
      "home also shows discovery-scoped banners"
    );
    assert.deepEqual(visibleImageUrls(banners, "topic", false), [
      "/a.jpg",
      "/t.jpg",
    ]);
    assert.deepEqual(visibleImageUrls(banners, "all", false), ["/a.jpg"]);
    assert.deepEqual(
      visibleImageUrls(banners, "home", true),
      ["/a.jpg", "/h.jpg", "/d.jpg"],
      "the mobile variant list is built independently"
    );
  });
});
