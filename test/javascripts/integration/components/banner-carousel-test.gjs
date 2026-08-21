import { tracked } from "@glimmer/tracking";
import Evented from "@ember/object/evented";
import Service from "@ember/service";
import {
  blur,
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
  SCHEDULE_REFRESH_DELAY,
} from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel";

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

module("Integration | Component | BannerCarousel", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    this.siteSettings.discourse_banner_carousel_animation_mode = "overlay";
    this.siteSettings.discourse_banner_carousel_animation_easing = "gentle";
    this.owner.unregister("service:router");
    this.owner.register("service:router", RouterStub);
    this.router = this.owner.lookup("service:router");
    this.requests = [];

    pretender.get("/banner-carousel/banners.json", (request) => {
      const route = request.queryParams.route;
      this.requests.push(route);
      const banners =
        route === "home"
          ? HOME_BANNERS
          : [
              {
                id: 3,
                title: "Discovery banner",
                alt_text: "",
                blank_image: true,
                page_scope: "discovery",
              },
            ];
      return response({ banners });
    });
  });

  test("loads the normalized route and keeps one instance across route changes", async function (assert) {
    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    assert.deepEqual(this.requests, ["home"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });
    assert.dom(".dbc-banner-carousel__title").hasText("Home one");

    this.router.changeRoute("discovery.top", "/top");
    await waitUntil(
      () =>
        find(".dbc-banner-carousel__title")?.textContent === "Discovery banner"
    );

    assert.deepEqual(this.requests, ["home", "discovery"]);
    assert.dom(".dbc-banner-carousel").exists({ count: 1 });

    this.router.changeRoute("discovery.latest", "/latest");
    await waitUntil(() => this.requests.length === 3);
    assert.strictEqual(
      this.requests.at(-1),
      "discovery",
      "an explicit default discovery URL is not treated as the homepage"
    );
  });

  test("ignores a stale response from the previous route", async function (assert) {
    let resolveDiscovery;
    pretender.get("/banner-carousel/banners.json", (request) => {
      const route = request.queryParams.route;
      this.requests.push(route);
      if (route === "discovery") {
        return new Promise((resolve) => {
          resolveDiscovery = () =>
            resolve(
              response({
                banners: [
                  {
                    id: 10,
                    title: "Stale discovery banner",
                    blank_image: true,
                    page_scope: "discovery",
                  },
                ],
              })
            );
        });
      }

      const banner =
        route === "topic"
          ? {
              id: 11,
              title: "Current topic banner",
              blank_image: true,
              page_scope: "topic",
            }
          : HOME_BANNERS[0];
      return response({ banners: [banner] });
    });

    await render(<template><BannerCarousel /></template>);
    await waitFor(".dbc-banner-carousel");

    this.router.changeRoute("discovery.top", "/top");
    await waitUntil(() => resolveDiscovery);
    this.router.changeRoute("topic.fromParams", "/t/current/1");
    await waitUntil(
      () =>
        find(".dbc-banner-carousel__title")?.textContent ===
        "Current topic banner"
    );

    resolveDiscovery();
    await settled();

    assert.dom(".dbc-banner-carousel__title").hasText("Current topic banner");
    assert.deepEqual(this.requests, ["home", "discovery", "topic"]);
  });

  test("keeps a failed route hidden while its background retry is pending", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout"],
    });
    let discoveryRequests = 0;
    let resolveRetry;

    pretender.get("/banner-carousel/banners.json", (request) => {
      const route = request.queryParams.route;
      if (route === "home") {
        return response({ banners: HOME_BANNERS });
      }

      discoveryRequests += 1;
      if (discoveryRequests === 1) {
        return response(500, {});
      }

      return new Promise((resolve) => {
        resolveRetry = () =>
          resolve(
            response({
              banners: [
                {
                  id: 12,
                  title: "Recovered discovery banner",
                  blank_image: true,
                  page_scope: "discovery",
                },
              ],
            })
          );
      });
    });

    try {
      await render(<template><BannerCarousel /></template>);
      this.router.changeRoute("discovery.top", "/top");
      await settled();

      assert.dom(".dbc-banner-carousel").doesNotExist();

      clock.tick(SCHEDULE_REFRESH_DELAY);
      await Promise.resolve();

      assert.strictEqual(
        typeof resolveRetry,
        "function",
        "the scheduled retry started"
      );
      assert
        .dom(".dbc-banner-carousel")
        .doesNotExist("old route data stays hidden while retrying");

      resolveRetry();
      await settled();
      assert
        .dom(".dbc-banner-carousel__title")
        .hasText("Recovered discovery banner");
    } finally {
      resolveRetry?.();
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

  test("keeps the current banners and slide when a background refresh fails", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldAdvanceTime: true,
      shouldClearNativeTimers: true,
      toFake: ["setTimeout", "clearTimeout"],
    });
    let requestCount = 0;

    pretender.get("/banner-carousel/banners.json", () => {
      requestCount += 1;
      return requestCount === 1
        ? response({ banners: HOME_BANNERS })
        : response(500, {});
    });

    try {
      await render(<template><BannerCarousel /></template>);
      await click(".dbc-banner-carousel__autoplay");
      await click(".dbc-banner-carousel__dot:nth-child(2)");

      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      clock.tick(SCHEDULE_REFRESH_DELAY);
      await settled();

      assert.strictEqual(requestCount, 2);
      assert.dom(".dbc-banner-carousel").exists();
      assert.dom(".dbc-banner-carousel__dot").exists({ count: 2 });
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");
      assert
        .dom(".dbc-banner-carousel__dot:nth-child(2)")
        .hasAttribute("aria-current", "true");
    } finally {
      await clearRender();
      clock.restore();
    }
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

  test("keeps hover and focus pauses independent", async function (assert) {
    const clock = sinon.useFakeTimers({
      shouldClearNativeTimers: true,
      toFake: ["setInterval", "clearInterval"],
    });

    try {
      await render(<template><BannerCarousel /></template>);

      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      await triggerEvent(".dbc-banner-carousel", "mouseenter");
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      await focus(".dbc-banner-carousel");
      await triggerEvent(".dbc-banner-carousel", "mouseleave");
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home two");

      await blur(".dbc-banner-carousel");
      clock.tick(AUTOPLAY_DELAY);
      await settled();
      assert.dom(".dbc-banner-carousel__title").hasText("Home one");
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
});
