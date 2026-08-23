import { tracked } from "@glimmer/tracking";
import Evented from "@ember/object/evented";
import Service from "@ember/service";
import {
  clearRender,
  click,
  find,
  focus,
  render,
  settled,
  triggerEvent,
  triggerKeyEvent,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import sinon from "sinon";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import BannerCarousel, {
  AUTOPLAY_DELAY,
  BANNERS_CHANGED_CHANNEL,
  DEFAULT_ANIMATION_DURATION,
  MAX_ANIMATION_DURATION,
  MIN_ANIMATION_DURATION,
  PAUSE_STORAGE_KEY,
  RETRY_DELAY,
  SCHEDULE_REFRESH_DELAY,
} from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel";
import { resetBannerPreload } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";

const HOME_BANNERS = [
  {
    id: 1,
    title: "Home one",
    alt_text: "",
    blank_image: true,
    page_scope: "home",
  },
  {
    id: 2,
    title: "Home two",
    alt_text: "",
    blank_image: true,
    page_scope: "home",
  },
];

const DISCOVERY_BANNER = {
  id: 3,
  title: "Discovery banner",
  alt_text: "",
  blank_image: true,
  page_scope: "discovery",
};

const TOPIC_BANNER = {
  id: 7,
  title: "Topic banner",
  alt_text: "",
  blank_image: true,
  page_scope: "topic",
};

// The carousel always works on the full active list and scopes locally, so
// the endpoint mock serves every scope at once. Individual tests may swap in
// a different payload (e.g. theme-scoped fixtures) for their assertions.
const FULL_BANNERS = [...HOME_BANNERS, DISCOVERY_BANNER, TOPIC_BANNER];

// Tests that need a different payload (e.g. theme-scoped fixtures) set this
// instead of registering a competing handler: pretender keeps the FIRST
// matching registration, so a later per-test get() would never be used.
let themeScopedBanners = null;

class RouterStub extends Service.extend(Evented) {
  @tracked currentRouteName = "discovery.latest";
  @tracked currentURL = "/";
  @tracked currentRoute = { name: "discovery.latest", attributes: {} };

  changeRoute(name, url, attributes = {}) {
    const to = { name, attributes };
    this.trigger("routeWillChange", { to });
    this.currentRouteName = name;
    this.currentURL = url;
    this.currentRoute = to;
    this.trigger("routeDidChange", { to });
  }
}

// Minimal stand-in so tests can emit banner-change nudges deterministically.
class MessageBusStub extends Service {
  handlers = {};

  subscribe(channel, callback) {
    (this.handlers[channel] ||= []).push(callback);
  }

  unsubscribe(channel, callback) {
    this.handlers[channel] = (this.handlers[channel] || []).filter(
      (candidate) => candidate !== callback
    );
  }

  emit(channel, message) {
    for (const callback of this.handlers[channel] || []) {
      callback(message);
    }
  }
}

module("Integration | Component | BannerCarousel", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    resetBannerPreload();
    window.localStorage.removeItem(PAUSE_STORAGE_KEY);
    this.siteSettings.discourse_banner_carousel_animation_mode = "overlay";
    this.siteSettings.discourse_banner_carousel_animation_easing = "gentle";
    this.siteSettings.discourse_banner_carousel_autoplay_interval = 5;
    this.siteSettings.discourse_banner_carousel_animation_duration =
      DEFAULT_ANIMATION_DURATION;
    this.siteSettings.discourse_banner_carousel_copy_style = "bar";
    this.siteSettings.discourse_banner_carousel_copy_position = "bottom_left";
    this.siteSettings.discourse_banner_carousel_ken_burns = false;
    this.siteSettings.discourse_banner_carousel_controls_position = "overlay";
    this.siteSettings.discourse_banner_carousel_parallax = true;
    this.siteSettings.discourse_banner_carousel_parallax_strength = 22;
    this.siteSettings.discourse_banner_carousel_edge_shadow = true;
    this.owner.unregister("service:router");
    this.owner.register("service:router", RouterStub);
    this.router = this.owner.lookup("service:router");
    this.owner.unregister("service:message-bus");
    this.owner.register("service:message-bus", MessageBusStub);
    this.messageBus = this.owner.lookup("service:message-bus");
    this.requests = [];

    pretender.get("/banner-carousel/banners.json", (request) => {
      this.requests.push(request.queryParams.preload ?? "");
      return response({ banners: themeScopedBanners ?? FULL_BANNERS });
    });
  });

  test("loads the full active list once and switches routes locally", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.deepEqual(this.requests, ["1"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    this.router.changeRoute("discovery.top", "/top");
    await waitUntil(
      () =>
        find(".dbc-banner-carousel__title")?.textContent === "Discovery banner"
    );

    assert.deepEqual(
      this.requests,
      ["1"],
      "a route change re-filters locally instead of hitting the endpoint"
    );
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });

    this.router.changeRoute("topic.fromParams", "/t/slug/1");
    await waitUntil(
      () =>
        find(".dbc-banner-carousel__title")?.textContent === "Topic banner"
    );

    // Back to the homepage: an explicit "/" is homepage scope again.
    this.router.changeRoute("discovery.latest", "/");
    await waitUntil(
      () => find(".dbc-banner-carousel__title")?.textContent === "Home one"
    );
    assert.deepEqual(this.requests, ["1"]);
  });

  test("waits for the router to settle before the first request", async function (assert) {
    // Simulate didInsert running before the initial boot transition settles:
    // the router has not populated currentRoute/currentRouteName yet.
    this.router.currentRouteName = "";
    this.router.currentURL = null;
    this.router.currentRoute = null;

    await render(<template><BannerCarousel /></template>);
    await settled();

    assert.deepEqual(
      this.requests,
      [],
      "no request is fired while the route is still unknown"
    );

    this.router.changeRoute("discovery.latest", "/");
    await waitFor(".dbc-banner-carousel");

    assert.deepEqual(this.requests, ["1"]);
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");
  });

  test("requests banners on mount when the first routeDidChange fired before construction", async function (assert) {
    // Production boots fire the initial routeDidChange before the application
    // outlet instantiates the carousel, so the constructor subscription finds
    // no listener yet and only the mount-time hook can start the first load
    // against the already-settled route.
    this.router.changeRoute("discovery.top", "/top");

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.deepEqual(this.requests, ["1"]);
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
  });

  test("a slow background refresh cannot clobber a newer route state", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    // A refresh whose response lags behind a route change.
    let resolveRefresh;
    pretender.get("/banner-carousel/banners.json", () => {
      this.requests.push("refresh");
      return new Promise((resolve) => {
        resolveRefresh = () =>
          resolve(
            response({
              banners: FULL_BANNERS.map((banner) => ({
                ...banner,
                title: `${banner.title} refreshed`,
              })),
            })
          );
      });
    });

    this.messageBus.emit(BANNERS_CHANGED_CHANNEL, { digest: "digest-2" });
    await waitUntil(() => resolveRefresh);

    this.router.changeRoute("discovery.top", "/top");
    await settled();
    assert
      .dom(".dbc-banner-carousel__title")
      .hasText("Discovery banner", "old content keeps rendering for the new route");

    resolveRefresh();
    await settled();

    assert.deepEqual(this.requests, ["1", "refresh"]);
    assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner refreshed");
  });

  test("retries a failed foreground load after RETRY_DELAY", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout"],
    });
    let homeRequests = 0;
    let resolveRetry;

    pretender.get("/banner-carousel/banners.json", () => {
      this.requests.push("1");
      homeRequests += 1;
      if (homeRequests === 1) {
        return response(500, {});
      }
      return new Promise((resolve) => {
        resolveRetry = () =>
          resolve(
            response({
              banners: [
                {
                  id: 5,
                  title: "Recovered home banner",
                  alt_text: "",
                  blank_image: true,
                  page_scope: "home",
                },
                ...FULL_BANNERS.filter((banner) => banner.id !== 5),
              ],
            })
          );
      });
    });

    try {
      await render(<template><BannerCarousel /></template>);
      await settled();

      assert.dom(".dbc-banner-carousel").doesNotExist();
      assert.deepEqual(this.requests, ["1"]);

      clock.tick(RETRY_DELAY - 1);
      await Promise.resolve();
      assert.strictEqual(
        typeof resolveRetry,
        "undefined",
        "a failed initial load is not retried before RETRY_DELAY"
      );

      clock.tick(1);
      await Promise.resolve();

      assert.strictEqual(
        typeof resolveRetry,
        "function",
        "the quick retry started after RETRY_DELAY"
      );
      assert
        .dom(".dbc-banner-carousel")
        .doesNotExist("old data stays hidden while retrying");

      resolveRetry();
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Recovered home banner");
    } finally {
      resolveRetry?.();
      await clearRender();
      clock.restore();
    }
  });

  test("a failed background refresh keeps content and recovers on the next cadence", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout"],
    });
    let requestCount = 0;
    let resolveRecovery;

    pretender.get("/banner-carousel/banners.json", () => {
      requestCount += 1;
      if (requestCount <= 1) {
        return response({ banners: FULL_BANNERS });
      }
      if (requestCount === 2) {
        return response(500, {});
      }
      return new Promise((resolve) => {
        resolveRecovery = () =>
          resolve(
            response({
              banners: FULL_BANNERS.map((banner) => ({
                ...banner,
                title: `${banner.title} refreshed`,
              })),
            })
          );
      });
    });

    try {
      await render(<template><BannerCarousel /></template>);
      await waitFor(".dbc-banner-carousel");

      clock.tick(SCHEDULE_REFRESH_DELAY);
      await settled();

      assert.strictEqual(requestCount, 2);
      assert
        .dom(".dbc-banner-carousel")
        .exists("failed background refreshes never blank the carousel");
      assert.dom(".dbc-banner-carousel__title").hasText("Home one");

      clock.tick(SCHEDULE_REFRESH_DELAY);
      await settled();
      assert.strictEqual(typeof resolveRecovery, "function");
      assert
        .dom(".dbc-banner-carousel__title")
        .hasText("Home one", "old content stays visible while recovering");

      resolveRecovery();
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home one refreshed");
    } finally {
      resolveRecovery?.();
      await clearRender();
      clock.restore();
    }
  });

  test("preserves the current banner by id after a scheduled background refresh", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout"],
    });
    const thirdBanner = {
      id: 4,
      title: "Home three",
      alt_text: "",
      blank_image: true,
      page_scope: "home",
    };
    let requestCount = 0;

    pretender.get("/banner-carousel/banners.json", () => {
      requestCount += 1;
      const banners =
        requestCount === 1
          ? [...HOME_BANNERS, thirdBanner]
          : [
              { ...thirdBanner, title: "Home three refreshed" },
              { ...HOME_BANNERS[0], title: "Home one refreshed" },
              { ...HOME_BANNERS[1], title: "Home two refreshed" },
            ];
      return response({ banners });
    });

    try {
      await render(<template><BannerCarousel /></template>);
      await click(".dbc-banner-carousel__autoplay");
      await click(".dbc-banner-carousel__dot:nth-child(2)");

      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      clock.tick(SCHEDULE_REFRESH_DELAY);
      await settled();

      assert.strictEqual(requestCount, 2);
      assert.dom(".dbc-banner-carousel__title").hasText("Home two refreshed");
      assert
        .dom(".dbc-banner-carousel__dot:nth-child(3)")
        .hasAttribute("aria-current", "true");
    } finally {
      await clearRender();
      clock.restore();
    }
  });

  test("a MessageBus nudge refreshes in the background; matching digests cost nothing", async function (assert) {
    let requestCount = 0;
    pretender.get("/banner-carousel/banners.json", () => {
      requestCount += 1;
      return response({ banners: FULL_BANNERS, digest: "digest-1" });
    });

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    const initialRequests = requestCount;

    // A nudge carrying the digest this tab already renders must not refetch.
    this.messageBus.emit(BANNERS_CHANGED_CHANNEL, { digest: "digest-1" });
    await settled();
    assert.strictEqual(requestCount, initialRequests);

    // An unknown digest means the payload changed elsewhere: refresh quietly.
    this.messageBus.emit(BANNERS_CHANGED_CHANNEL, { digest: "digest-2" });
    await settled();
    assert.strictEqual(requestCount, initialRequests + 1);
    assert.dom(".dbc-banner-carousel").exists();
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");
  });

  test("supports arrows, dots, keyboard navigation, and persistent pause", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.dom(".dbc-banner-carousel__autoplay").exists();
    assert
      .dom(".dbc-banner-carousel__dot:first-child")
      .hasAttribute("aria-current", "true");

    await click(".dbc-banner-carousel__arrow:last-child");
    assert.dom(".dbc-banner-carousel__title").hasText("Home two");

    await click(".dbc-banner-carousel__dot:first-child");
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    await triggerKeyEvent(".dbc-banner-carousel", "keydown", "ArrowRight");
    assert.dom(".dbc-banner-carousel__title").hasText("Home two");

    await triggerKeyEvent(".dbc-banner-carousel", "keydown", "Home");
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    await triggerKeyEvent(".dbc-banner-carousel", "keydown", "End");
    assert.dom(".dbc-banner-carousel__title").hasText("Home two");

    await click(".dbc-banner-carousel__autoplay");
    assert.dom(".dbc-banner-carousel__autoplay .d-icon-play").exists();

    this.router.changeRoute("discovery.top", "/top");
    await waitUntil(
      () =>
        find(".dbc-banner-carousel__title")?.textContent === "Discovery banner"
    );
    this.router.changeRoute("discovery.latest", "/");
    await waitUntil(
      () => find(".dbc-banner-carousel__title")?.textContent === "Home one"
    );
    assert
      .dom(".dbc-banner-carousel__autoplay .d-icon-play")
      .exists("the explicit pause survives route changes");
  });

  test("marks forward and backward navigation for directional animation", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-animation-overlay")
      .hasClass("dbc-easing-gentle");

    await click(".dbc-banner-carousel__arrow:last-child");
    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-is-forward")
      .hasClass("dbc-transition-odd");

    await click(".dbc-banner-carousel__arrow:last-child");
    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-is-forward")
      .hasClass(
        "dbc-transition-even",
        "repeated forward navigation retriggers the animation"
      );

    await click(find(".dbc-banner-carousel__arrow"));
    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-is-backward")
      .hasClass("dbc-transition-odd");
  });

  test("keeps the previous banner until the incoming animation finishes", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    await click(".dbc-banner-carousel__arrow:last-child");

    assert.dom(".dbc-banner-carousel__layer").exists({ count: 2 });
    assert
      .dom(".dbc-banner-carousel__layer.--incoming .dbc-banner-carousel__title")
      .hasText("Home two");
    assert
      .dom(".dbc-banner-carousel__layer.--outgoing")
      .hasAttribute("aria-hidden", "true");
    assert
      .dom(".dbc-banner-carousel__layer.--outgoing .dbc-banner-carousel__title")
      .hasText("Home one");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--outgoing")).position,
      "absolute",
      "the outgoing banner cannot change the viewport height"
    );
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--outgoing"))
        .animationName,
      "none",
      "overlay mode keeps the outgoing banner stationary"
    );

    const viewportBefore = find(
      ".dbc-banner-carousel__viewport"
    ).getBoundingClientRect();
    const incomingBefore = find(
      ".dbc-banner-carousel__layer.--incoming"
    ).getBoundingClientRect();

    await triggerEvent(
      ".dbc-banner-carousel__layer.--incoming",
      "animationend"
    );

    const viewportAfter = find(
      ".dbc-banner-carousel__viewport"
    ).getBoundingClientRect();
    const incomingAfter = find(
      ".dbc-banner-carousel__layer.--incoming"
    ).getBoundingClientRect();

    assert.dom(".dbc-banner-carousel__layer").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__layer.--outgoing").doesNotExist();
    assert
      .dom(".dbc-banner-carousel__viewport")
      .doesNotHaveClass("dbc-is-forward")
      .doesNotHaveClass("dbc-transition-odd");
    assert.true(
      Math.abs(viewportAfter.top - viewportBefore.top) <= 0.5,
      "the viewport does not move vertically when the outgoing banner is removed"
    );
    assert.true(
      Math.abs(viewportAfter.height - viewportBefore.height) <= 0.5,
      "the viewport height stays stable when the outgoing banner is removed"
    );
    assert.true(
      Math.abs(incomingAfter.top - incomingBefore.top) <= 0.5,
      "the incoming banner keeps its final vertical position"
    );
    assert.true(
      Math.abs(incomingAfter.height - incomingBefore.height) <= 0.5,
      "the incoming banner keeps its final height"
    );
  });

  test("applies slide mode and the selected easing to both layers", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_mode = "slide";
    this.siteSettings.discourse_banner_carousel_animation_easing = "snappy";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    await click(".dbc-banner-carousel__arrow:last-child");

    const viewport = find(".dbc-banner-carousel__viewport");
    const incoming = find(".dbc-banner-carousel__layer.--incoming");
    const outgoing = find(".dbc-banner-carousel__layer.--outgoing");

    assert
      .dom(viewport)
      .hasClass("dbc-animation-slide")
      .hasClass("dbc-easing-snappy");
    assert.strictEqual(
      getComputedStyle(incoming).animationName,
      "dbc-banner-slide-in-odd"
    );
    assert.strictEqual(
      getComputedStyle(outgoing).animationName,
      "dbc-banner-slide-out-odd",
      "the outgoing banner moves with the incoming banner"
    );
    assert.strictEqual(
      getComputedStyle(viewport)
        .getPropertyValue("--dbc-animation-easing")
        .trim(),
      "cubic-bezier(0.16, 1, 0.3, 1)"
    );
  });

  test("falls back to overlay and gentle motion for invalid settings", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_mode = "unknown";
    this.siteSettings.discourse_banner_carousel_animation_easing = "unknown";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-animation-overlay")
      .hasClass("dbc-easing-gentle");
  });

  test("autoplays with the configured interval from site settings", async function (assert) {
    this.siteSettings.discourse_banner_carousel_autoplay_interval = 2;
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);

      clock.tick(1999);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home one");

      clock.tick(1);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");
    } finally {
      await clearRender();
      clock.restore();
    }
  });

  test("falls back to the default interval for invalid autoplay settings", async function (assert) {
    this.siteSettings.discourse_banner_carousel_autoplay_interval = 0;
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);

      clock.tick(AUTOPLAY_DELAY - 1);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home one");

      clock.tick(1);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");
    } finally {
      await clearRender();
      clock.restore();
    }
  });

  test("autoplay continues through hovering, focusing, and clicking", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);

      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      // Hovering the carousel must neither pause nor clear the progress.
      await triggerEvent(".dbc-banner-carousel", "mouseenter");
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert
        .dom(".dbc-banner-carousel__title")
        .hasText("Home one", "hovering does not stop autoplay");

      // Clicking a dot leaves focus inside the carousel; autoplay must keep
      // running anyway (the old behavior silently disabled it).
      await click(".dbc-banner-carousel__dot:nth-child(2)");
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");
      assert
        .dom(".dbc-banner-carousel")
        .hasClass(
          "dbc-is-autoplaying",
          "a dot click does not disable autoplay"
        );
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home one");

      // Keyboard focus on the region behaves the same.
      await focus(".dbc-banner-carousel");
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert
        .dom(".dbc-banner-carousel__title")
        .hasText("Home two", "focusing does not stop autoplay");
    } finally {
      await clearRender();
      clock.restore();
    }
  });

  test("continues autoplay when a route transition is aborted", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);

      this.router.trigger("routeWillChange", {
        to: { name: "discovery.top" },
      });
      clock.tick(AUTOPLAY_DELAY);
      await settled();

      assert.dom(".dbc-banner-carousel__title").hasText("Home two");
    } finally {
      await clearRender();
      clock.restore();
    }
  });

  test("stops listening for route changes after destruction", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    const requestCount = this.requests.length;

    await clearRender();
    this.router.changeRoute("discovery.top", "/top");
    await settled();

    assert.strictEqual(this.requests.length, requestCount);
  });

  test("clears the scheduled refresh and autoplay timers when destroyed", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout", "setInterval", "clearInterval"],
    });
    let clearTimeoutSpy;
    let clearIntervalSpy;

    try {
      await render(<template><BannerCarousel /></template>);

      clearTimeoutSpy = sinon.spy(window, "clearTimeout");
      clearIntervalSpy = sinon.spy(window, "clearInterval");
      await clearRender();

      assert.true(clearTimeoutSpy.called, "the schedule timeout was cleared");
      assert.true(clearIntervalSpy.called, "the autoplay interval was cleared");
    } finally {
      await clearRender();
      clearTimeoutSpy?.restore();
      clearIntervalSpy?.restore();
      clock.restore();
    }
  });

  test("does not autoplay when reduced motion is preferred", async function (assert) {
    const originalMatchMedia = window.matchMedia;
    window.matchMedia = () => ({ matches: true });
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);
      clock.tick(AUTOPLAY_DELAY * 2);
      await settled();

      assert.dom(".dbc-banner-carousel__title").hasText("Home one");
      assert.dom(".dbc-banner-carousel__autoplay").doesNotExist();
      assert
        .dom(".dbc-banner-carousel__viewport")
        .doesNotHaveClass("dbc-is-forward")
        .doesNotHaveClass("dbc-is-backward");
    } finally {
      await clearRender();
      clock.restore();
      window.matchMedia = originalMatchMedia;
    }
  });

  test("does not request banners in admin and hides an empty response", async function (assert) {
    this.router.currentRouteName = "adminPlugins.show";
    this.router.currentURL = "/admin/plugins/discourse-banner-carousel";
    this.router.currentRoute = { name: "adminPlugins.show", attributes: {} };

    await render(<template><BannerCarousel /></template>);

    assert.deepEqual(this.requests, []);
    assert.dom(".dbc-banner-carousel").doesNotExist();

    await clearRender();
    this.router.currentRouteName = "discovery.latest";
    this.router.currentURL = "/";
    this.router.currentRoute = {
      name: "discovery.latest",
      attributes: {},
    };
    pretender.get("/banner-carousel/banners.json", () =>
      response({ banners: [] })
    );

    await render(<template><BannerCarousel /></template>);

    assert.dom(".dbc-banner-carousel").doesNotExist();
  });

  test("applies fade mode with a stationary previous banner", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_mode = "fade";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    await click(".dbc-banner-carousel__arrow:last-child");

    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-animation-fade");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--incoming"))
        .animationName,
      "dbc-banner-fade-in"
    );
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--outgoing"))
        .animationName,
      "none",
      "fade mode keeps the outgoing banner stationary"
    );
  });

  test("none mode switches instantly without transition classes", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_mode = "none";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    await click(".dbc-banner-carousel__arrow:last-child");

    assert.dom(".dbc-banner-carousel__title").hasText("Home two");
    assert
      .dom(".dbc-banner-carousel__viewport")
      .doesNotHaveClass("dbc-is-forward")
      .doesNotHaveClass("dbc-transition-odd");
    assert.dom(".dbc-banner-carousel__layer").exists({ count: 1 });
  });

  test("exposes the configured animation duration as a CSS variable", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_duration = 700;

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-animation-duration")
        .trim(),
      "700ms"
    );
  });

  test("clamps out-of-range and invalid animation durations", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_duration =
      MIN_ANIMATION_DURATION - 50;

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-animation-duration")
        .trim(),
      `${MIN_ANIMATION_DURATION}ms`
    );

    await clearRender();
    this.siteSettings.discourse_banner_carousel_animation_duration =
      MAX_ANIMATION_DURATION + 5000;
    await render(<template><BannerCarousel /></template>);
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-animation-duration")
        .trim(),
      `${MAX_ANIMATION_DURATION}ms`
    );
  });

  test("applies copy style, position, and Ken Burns classes with safe fallbacks", async function (assert) {
    this.siteSettings.discourse_banner_carousel_copy_style = "scrim";
    this.siteSettings.discourse_banner_carousel_copy_position = "center";
    this.siteSettings.discourse_banner_carousel_ken_burns = true;

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-copy-scrim")
      .hasClass("dbc-pos-center")
      .hasClass("dbc-ken-burns");

    await clearRender();
    this.siteSettings.discourse_banner_carousel_copy_style = "bogus";
    this.siteSettings.discourse_banner_carousel_copy_position = "bogus";
    this.siteSettings.discourse_banner_carousel_ken_burns = false;
    await render(<template><BannerCarousel /></template>);
    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-copy-bar")
      .hasClass("dbc-pos-bottom_left")
      .doesNotHaveClass("dbc-ken-burns");
  });

  test("shows autoplay progress only while autoplay runs", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert
      .dom(".dbc-banner-carousel")
      .hasClass("dbc-is-autoplaying");
    assert.dom(".dbc-banner-carousel__dot-fill").exists({ count: 2 });

    await click(".dbc-banner-carousel__autoplay");
    assert
      .dom(".dbc-banner-carousel")
      .doesNotHaveClass("dbc-is-autoplaying");

    await click(".dbc-banner-carousel__autoplay");
    assert.dom(".dbc-banner-carousel").hasClass("dbc-is-autoplaying");
  });

  test("remembers an explicit pause across re-renders", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    await click(".dbc-banner-carousel__autoplay");
    assert.strictEqual(
      window.localStorage.getItem(PAUSE_STORAGE_KEY),
      "1",
      "the pause preference is written to local storage"
    );

    await clearRender();
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert
      .dom(".dbc-banner-carousel__autoplay .d-icon-play")
      .exists("the pause preference survives a full re-render");

    await click(".dbc-banner-carousel__autoplay");
    assert.strictEqual(
      window.localStorage.getItem(PAUSE_STORAGE_KEY),
      null,
      "resuming clears the stored preference"
    );
  });

  test("pauses timers while hidden and refreshes when visible again", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval", "setTimeout", "clearTimeout"],
    });
    const originalHidden = Object.getOwnPropertyDescriptor(
      document,
      "hidden"
    );
    const setHidden = (value) =>
      Object.defineProperty(document, "hidden", {
        configurable: true,
        get: () => value,
      });

    try {
      await render(<template><BannerCarousel /></template>);
      await waitFor(".dbc-banner-carousel");
      const requestsAfterLoad = this.requests.length;

      setHidden(true);
      document.dispatchEvent(new Event("visibilitychange"));
      clock.tick(AUTOPLAY_DELAY * 2);
      await settled();
      assert
        .dom(".dbc-banner-carousel__title")
        .hasText("Home one", "a hidden tab does not advance the carousel");

      setHidden(false);
      document.dispatchEvent(new Event("visibilitychange"));
      await settled();

      assert.strictEqual(
        this.requests.length,
        requestsAfterLoad + 1,
        "becoming visible triggers one background refresh"
      );
      assert
        .dom(".dbc-banner-carousel")
        .hasClass("dbc-is-autoplaying", "autoplay resumes when visible");
    } finally {
      if (originalHidden) {
        Object.defineProperty(document, "hidden", originalHidden);
      } else {
        delete document.hidden;
      }
      await clearRender();
      clock.restore();
    }
  });

  test("a horizontal touch swipe commits to the next banner", async function (assert) {
    // Even with an overshooting site-wide curve configured, the release
    // settle must land on its own plain smooth ease.
    this.siteSettings.discourse_banner_carousel_animation_easing = "back";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    const viewport = find(".dbc-banner-carousel__viewport");

    // The travel spans well past the relative commit threshold on any
    // viewport width, so the release commits by distance alone.
    await triggerEvent(viewport, "pointerdown", {
      pointerId: 7,
      pointerType: "touch",
      clientX: 900,
      clientY: 80,
    });
    await triggerEvent(viewport, "pointermove", {
      pointerId: 7,
      pointerType: "touch",
      clientX: 140,
      clientY: 84,
    });

    assert
      .dom(viewport)
      .hasClass("dbc-is-dragging", "an active drag marks the viewport");
    assert
      .dom(viewport)
      .hasClass(
        "dbc-is-forward",
        "the drag marks its direction for the directional shadow"
      );
    assert
      .dom(".dbc-banner-carousel__layer.--under")
      .exists("the swipe target waits underneath the dragged banner");
    assert
      .dom(".dbc-banner-carousel__layer.--under .dbc-banner-carousel__title")
      .hasText("Home two");

    await triggerEvent(viewport, "pointerup", {
      pointerId: 7,
      pointerType: "touch",
      clientX: 130,
      clientY: 85,
    });

    // The release eases both travelling layers into place; the committed
    // banner takes over only once that settle motion has finished.
    assert
      .dom(viewport)
      .doesNotHaveClass("dbc-is-dragging")
      .hasClass("dbc-is-settling", "the release animates towards the target");
    assert.strictEqual(
      window.getComputedStyle(find(".dbc-banner-carousel__layer.--incoming"))
        .transitionTimingFunction,
      "cubic-bezier(0.215, 0.61, 0.355, 1)",
      "the settle glides on a plain smooth ease without overshoot"
    );
    assert
      .dom(".dbc-banner-carousel__layer.--under")
      .exists("the target keeps travelling until the settle lands");
    await waitUntil(() => !find(".dbc-banner-carousel__layer.--under"), {
      timeout: 2000,
    });
    assert.dom(viewport).doesNotHaveClass("dbc-is-settling");
    assert.dom(".dbc-banner-carousel__title").hasText("Home two");
  });

  test("a committed touch swipe hands the active dot back to the progress bar", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    const viewport = find(".dbc-banner-carousel__viewport");
    const dots = find(".dbc-banner-carousel__dots");
    const runBefore = dots.getAttribute("data-autoplay-run");

    await triggerEvent(viewport, "pointerdown", {
      pointerId: 11,
      pointerType: "touch",
      clientX: 900,
      clientY: 80,
    });
    await triggerEvent(viewport, "pointermove", {
      pointerId: 11,
      pointerType: "touch",
      clientX: 140,
      clientY: 84,
    });
    await triggerEvent(viewport, "pointerup", {
      pointerId: 11,
      pointerType: "touch",
      clientX: 130,
      clientY: 85,
    });

    // The release eases both travelling layers into place; the committed
    // banner takes over only once that settle motion has finished.
    await waitUntil(() => !find(".dbc-banner-carousel__layer.--under"), {
      timeout: 2000,
    });

    assert
      .dom(".dbc-banner-carousel")
      .hasClass("dbc-is-autoplaying", "autoplay resumes after the swipe");
    assert.notStrictEqual(
      dots.getAttribute("data-autoplay-run"),
      runBefore,
      "the resumed autoplay is a fresh run"
    );

    const activeDot = find(".dbc-banner-carousel__dot:nth-child(2)");
    assert
      .dom(activeDot)
      .hasClass("dbc-is-active", "the swiped-to slide owns the active dot");
    assert.strictEqual(
      window.getComputedStyle(activeDot, "::before").opacity,
      "0",
      "the replaced dot hides instantly instead of lingering"
    );
    assert.strictEqual(
      window.getComputedStyle(activeDot, "::before").transitionProperty,
      "none",
      "no transition can be orphaned by the touch gesture"
    );

    const activeFill = activeDot.querySelector(".dbc-banner-carousel__dot-fill");
    await waitUntil(() => window.getComputedStyle(activeFill).opacity === "1", {
      timeout: 2000,
    });
    assert.ok(
      ["dbc-dot-progress", "dbc-dot-progress-alt"].includes(
        window.getComputedStyle(activeFill, "::after").animationName
      ),
      "the progress fill animates on the fresh run"
    );
    assert.strictEqual(
      window.getComputedStyle(activeDot, "::before").height,
      window.getComputedStyle(activeFill).height,
      "the capsule matches the unselected dots' thickness"
    );
  });

  test("a short or vertical swipe springs back without changing slides", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    const viewport = find(".dbc-banner-carousel__viewport");

    await triggerEvent(viewport, "pointerdown", {
      pointerId: 3,
      pointerType: "touch",
      clientX: 200,
      clientY: 80,
    });
    // 5px of travel keeps this strictly below the 10px activation distance.
    await triggerEvent(viewport, "pointermove", {
      pointerId: 3,
      pointerType: "touch",
      clientX: 195,
      clientY: 82,
    });

    assert
      .dom(viewport)
      .doesNotHaveClass(
        "dbc-is-dragging",
        "a movement below the activation distance never starts a drag"
      );
    assert.dom(".dbc-banner-carousel__layer.--under").doesNotExist();

    await triggerEvent(viewport, "pointerup", {
      pointerId: 3,
      pointerType: "touch",
      clientX: 194,
      clientY: 83,
    });
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    await triggerEvent(viewport, "pointerdown", {
      pointerId: 4,
      pointerType: "touch",
      clientX: 200,
      clientY: 80,
    });
    await triggerEvent(viewport, "pointermove", {
      pointerId: 4,
      pointerType: "touch",
      clientX: 205,
      clientY: 160,
    });
    assert
      .dom(viewport)
      .doesNotHaveClass(
        "dbc-is-dragging",
        "vertical intent keeps scrolling for the page, not the carousel"
      );

    await triggerEvent(viewport, "pointercancel", {
      pointerId: 4,
      pointerType: "touch",
      clientX: 205,
      clientY: 170,
    });
    assert
      .dom(".dbc-banner-carousel__layer.--under")
      .doesNotExist("canceling drops any pending gesture state");
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    // A real but short horizontal drag activates, then springs back with the
    // settle animation instead of snapping or changing slides.
    await triggerEvent(viewport, "pointerdown", {
      pointerId: 5,
      pointerType: "touch",
      clientX: 200,
      clientY: 80,
    });
    await triggerEvent(viewport, "pointermove", {
      pointerId: 5,
      pointerType: "touch",
      clientX: 160,
      clientY: 84,
    });
    assert
      .dom(viewport)
      .hasClass("dbc-is-dragging", "a real short drag activates");
    assert
      .dom(".dbc-banner-carousel__layer.--under")
      .exists("the neighbour waits parked beside the dragged banner");

    // Let the velocity window drain so the release reads as a slow, short
    // drag rather than a flick.
    await new Promise((resolve) => setTimeout(resolve, 150));
    await triggerEvent(viewport, "pointerup", {
      pointerId: 5,
      pointerType: "touch",
      clientX: 160,
      clientY: 85,
    });
    assert
      .dom(viewport)
      .hasClass(
        "dbc-is-settling",
        "the rejected drag springs back animated"
      );
    await waitUntil(() => !viewport.classList.contains("dbc-is-settling"), {
      timeout: 2000,
    });
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");
    assert
      .dom(".dbc-banner-carousel")
      .hasClass(
        "dbc-is-autoplaying",
        "a spring back resumes autoplay on the same slide"
      );
    assert
      .dom(".dbc-banner-carousel__layer.--under")
      .doesNotExist("the parked neighbour is dropped after the spring back");
  });

  test("applies zoom mode with a stationary previous banner", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_mode = "zoom";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    await click(".dbc-banner-carousel__arrow:last-child");

    assert
      .dom(".dbc-banner-carousel__viewport")
      .hasClass("dbc-animation-zoom");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--incoming"))
        .animationName,
      "dbc-banner-zoom-in"
    );
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--outgoing"))
        .animationName,
      "none",
      "zoom mode keeps the outgoing banner stationary"
    );
  });

  test("exposes the expo and back easing curves", async function (assert) {
    this.siteSettings.discourse_banner_carousel_animation_easing = "expo";

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.dom(".dbc-banner-carousel__viewport").hasClass("dbc-easing-expo");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-animation-easing")
        .trim(),
      "cubic-bezier(0.19, 1, 0.22, 1)"
    );

    await clearRender();
    this.siteSettings.discourse_banner_carousel_animation_easing = "back";
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.dom(".dbc-banner-carousel__viewport").hasClass("dbc-easing-back");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-animation-easing")
        .trim(),
      "cubic-bezier(0.34, 1.56, 0.64, 1)"
    );
  });

  test("parallax and edge shadow decorate horizontal transitions only", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    const viewport = find(".dbc-banner-carousel__viewport");
    assert.dom(viewport).hasClass("dbc-parallax").hasClass("dbc-edge-shadow");
    assert.strictEqual(
      getComputedStyle(viewport).getPropertyValue("--dbc-parallax").trim(),
      "0.22"
    );

    await click(".dbc-banner-carousel__arrow:last-child");

    assert.strictEqual(
      getComputedStyle(
        find(".dbc-banner-carousel__layer.--incoming .dbc-banner-carousel__image")
      ).animationName,
      "dbc-banner-parallax-in-odd",
      "the incoming image lags behind its layer in overlay mode"
    );
    assert.strictEqual(
      getComputedStyle(
        find(".dbc-banner-carousel__layer.--outgoing .dbc-banner-carousel__image")
      ).animationName,
      "none",
      "the stationary overlay outgoing image never drifts"
    );
    assert.notEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--incoming"))
        .boxShadow,
      "none",
      "the travelling banner casts a depth shadow"
    );

    await clearRender();
    this.siteSettings.discourse_banner_carousel_animation_mode = "fade";
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    await click(".dbc-banner-carousel__arrow:last-child");

    assert.strictEqual(
      getComputedStyle(
        find(".dbc-banner-carousel__layer.--incoming .dbc-banner-carousel__image")
      ).animationName,
      "none",
      "fade mode has no horizontal travel, so the image does not drift"
    );
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__layer.--incoming"))
        .boxShadow,
      "none",
      "fade mode casts no travel shadow"
    );
  });

  test("clamps out-of-range and invalid parallax strengths", async function (assert) {
    this.siteSettings.discourse_banner_carousel_parallax_strength = 999;

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-parallax")
        .trim(),
      "0.4"
    );

    await clearRender();
    this.siteSettings.discourse_banner_carousel_parallax_strength = "bogus";
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert.strictEqual(
      getComputedStyle(find(".dbc-banner-carousel__viewport"))
        .getPropertyValue("--dbc-parallax")
        .trim(),
      "0.22"
    );
  });

  test("places the controls via the position setting with a safe fallback", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert
      .dom(".dbc-banner-carousel")
      .hasClass("dbc-controls-overlay");

    await clearRender();
    this.siteSettings.discourse_banner_carousel_controls_position = "below";
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert.dom(".dbc-banner-carousel").hasClass("dbc-controls-below");

    await clearRender();
    this.siteSettings.discourse_banner_carousel_controls_position = "bogus";
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");
    assert
      .dom(".dbc-banner-carousel")
      .hasClass("dbc-controls-overlay", "bogus values fall back to overlay");
  });

  test("scopes banners to the active interface theme", async function (assert) {
    const setThemeMeta = (content) => {
      document
        .querySelectorAll("meta[name='discourse_theme_id']")
        .forEach((element) => element.remove());
      if (content === null) {
        return;
      }
      const meta = document.createElement("meta");
      meta.name = "discourse_theme_id";
      meta.content = content;
      document.head.appendChild(meta);
    };

    themeScopedBanners = [
      ...FULL_BANNERS,
      {
        id: 8,
        title: "Theme fifteen banner",
        alt_text: "",
        blank_image: true,
        page_scope: "home",
        theme_ids: [15],
      },
      {
        id: 9,
        title: "Theme nine banner",
        alt_text: "",
        blank_image: true,
        page_scope: "home",
        theme_ids: ["9"],
      },
    ];

    try {
      // The stubbed route (discovery.latest) shows both home- and
      // discovery-scoped banners, so the unrestricted baseline is three
      // slides. Active theme 15 adds the theme-15 banner while the theme-9
      // banner stays hidden. "End" jumps to the last visible slide, proving
      // which restricted banner made the cut.
      setThemeMeta("15");
      await render(<template><BannerCarousel /></template>);
      await waitFor(".dbc-banner-carousel");

      assert.dom(".dbc-banner-carousel__dot").exists({ count: 4 });
      await triggerKeyEvent(".dbc-banner-carousel", "keydown", "End");
      assert.dom(".dbc-banner-carousel__title").hasText("Theme fifteen banner");

      await clearRender();

      // A different active theme swaps the deck without any extra request
      // semantics beyond the fresh boot; the theme-15 banner disappears.
      setThemeMeta("9");
      await render(<template><BannerCarousel /></template>);
      await waitFor(".dbc-banner-carousel");

      assert.dom(".dbc-banner-carousel__dot").exists({ count: 4 });
      await triggerKeyEvent(".dbc-banner-carousel", "keydown", "End");
      assert.dom(".dbc-banner-carousel__title").hasText("Theme nine banner");

      await clearRender();

      // Without a resolvable theme, restricted banners never render while
      // unrestricted ones still do.
      setThemeMeta(null);
      await render(<template><BannerCarousel /></template>);
      await waitFor(".dbc-banner-carousel");

      assert.dom(".dbc-banner-carousel__dot").exists({ count: 3 });
      await triggerKeyEvent(".dbc-banner-carousel", "keydown", "End");
      assert.dom(".dbc-banner-carousel__title").hasText("Discovery banner");
    } finally {
      themeScopedBanners = null;
      document
        .querySelectorAll("meta[name='discourse_theme_id']")
        .forEach((element) => element.remove());
      await clearRender();
    }
  });
});
