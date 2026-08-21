import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import willDestroy from "@ember/render-modifiers/modifiers/will-destroy";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { defaultHomepage } from "discourse/lib/utilities";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import BannerCarouselSlide from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel-slide";

export const AUTOPLAY_DELAY = 6000;
export const SCHEDULE_REFRESH_DELAY = 60_000;

const ANIMATION_MODES = new Set(["overlay", "slide"]);
const ANIMATION_EASINGS = new Set(["gentle", "smooth", "snappy", "linear"]);

export function routeScopeFor(
  routeName,
  homepage = defaultHomepage(),
  currentURL
) {
  const route = (routeName || "").toLowerCase();
  const homepageRoute = `discovery.${homepage || ""}`.toLowerCase();
  const currentPath = currentURL?.split(/[?#]/, 1)[0];
  const isHomepageURL = currentPath === "/" || currentURL === undefined;
  if (
    route === "discovery.index" ||
    (route === homepageRoute && isHomepageURL)
  ) {
    return "home";
  }
  if (route.startsWith("topic")) {
    return "topic";
  }
  if (
    route.includes("category") ||
    route === "discovery.categories" ||
    route === "discovery.subcategories"
  ) {
    return "category";
  }
  if (route.startsWith("discovery.")) {
    return "discovery";
  }
  return "all";
}

function numberedBanners(banners) {
  return banners.map((banner, index) => ({ banner, number: index + 1 }));
}

export default class BannerCarousel extends Component {
  @service router;
  @service siteSettings;

  @tracked banners = [];
  @tracked currentIndex = 0;
  @tracked loading = true;
  @tracked failed = false;
  @tracked pointerInside = false;
  @tracked focusWithin = false;
  @tracked userPaused = false;
  @tracked routeName = "";
  @tracked routeURL;
  @tracked previousBanner;
  @tracked previousNumber;
  @tracked transitionDirection;
  @tracked transitionSequence = 0;

  timer = null;
  scheduleTimer = null;
  reducedMotion = false;
  requestToken = 0;
  destroyed = false;

  get currentBanner() {
    return this.visibleBanners[this.currentIndex] || this.visibleBanners[0];
  }

  get currentNumber() {
    return this.currentBanner ? this.currentIndex + 1 : 0;
  }

  get announcementMode() {
    return this.userPaused || this.pointerInside || this.focusWithin
      ? "polite"
      : "off";
  }

  get shouldRender() {
    return (
      !this.loading &&
      !this.failed &&
      this.visibleBanners.length > 0 &&
      !this.isAdminRoute
    );
  }

  get visibleBanners() {
    return this.banners.filter((banner) => this.matchesRoute(banner));
  }

  get hasMultipleBanners() {
    return this.visibleBanners.length > 1;
  }

  get numberedVisibleBanners() {
    return numberedBanners(this.visibleBanners);
  }

  get isAdminRoute() {
    return this.routeName.toLowerCase().startsWith("admin");
  }

  get routeScope() {
    return routeScopeFor(this.routeName, defaultHomepage(), this.routeURL);
  }

  get transitionClass() {
    if (!this.transitionDirection || this.reducedMotion) {
      return "";
    }

    const sequence = this.transitionSequence % 2 === 0 ? "even" : "odd";
    return `dbc-is-${this.transitionDirection} dbc-transition-${sequence}`;
  }

  get animationMode() {
    const mode = this.siteSettings.discourse_banner_carousel_animation_mode;
    return ANIMATION_MODES.has(mode) ? mode : "overlay";
  }

  get animationEasing() {
    const easing = this.siteSettings.discourse_banner_carousel_animation_easing;
    return ANIMATION_EASINGS.has(easing) ? easing : "gentle";
  }

  get animationSettingsClass() {
    return `dbc-animation-${this.animationMode} dbc-easing-${this.animationEasing}`;
  }

  @action
  setup() {
    this.router.on("routeDidChange", this.onRouteChange);
    // In production (SSR + hydration) the first routeDidChange can fire before
    // this component mounts, so the subscription above misses it. When the
    // route is already resolved at mount time, request once immediately.
    // In tests the component mounts before the first routeDidChange (route not
    // yet resolved), so the subscription catches it and we skip the duplicate.
    if (this.router.currentRoute || this.router.currentRouteName) {
      this.requestBanners(this.router.currentRoute);
    }
  }

  async requestBanners(routeInfo, { background = false } = {}) {
    if (this.destroyed) {
      return;
    }

    const requestToken = ++this.requestToken;
    const previousBannerId = background ? this.currentBanner?.id : null;
    this.stopAutoplay();
    this.stopScheduleRefresh();
    this.loading = !background;
    if (!background) {
      this.failed = false;
      this.pointerInside = false;
      this.focusWithin = false;
    }
    this.routeName = routeInfo?.name || this.router.currentRouteName || "";
    this.routeURL = this.router.currentURL;
    this.reducedMotion =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

    if (this.isAdminRoute) {
      this.banners = [];
      this.stopAutoplay();
      this.loading = false;
      return;
    }

    try {
      const response = await ajax("/banner-carousel/banners.json", {
        data: { route: this.routeScope },
      });
      if (requestToken !== this.requestToken) {
        return;
      }
      this.failed = false;
      this.banners = Array.isArray(response?.banners) ? response.banners : [];
      const preservedIndex = this.visibleBanners.findIndex(
        (banner) => banner.id === previousBannerId
      );
      this.clearTransition();
      this.currentIndex = preservedIndex >= 0 ? preservedIndex : 0;
    } catch {
      if (requestToken === this.requestToken && !background) {
        this.failed = true;
      }
    } finally {
      if (requestToken === this.requestToken) {
        this.loading = false;
        if (!this.failed) {
          this.startAutoplay();
        }
        this.scheduleRefresh();
      }
    }
  }

  @action
  onRouteChange() {
    this.requestBanners(this.router.currentRoute);
  }

  @action
  teardown() {
    this.router.off("routeDidChange", this.onRouteChange);
    this.destroyed = true;
    this.requestToken += 1;
    this.stopAutoplay();
    this.stopScheduleRefresh();
  }

  @action
  scheduleRefresh() {
    this.stopScheduleRefresh();
    if (this.destroyed || this.isAdminRoute || typeof window === "undefined") {
      return;
    }

    this.scheduleTimer = window.setTimeout(() => {
      this.scheduleTimer = null;
      this.requestBanners(this.router.currentRoute, { background: true });
    }, SCHEDULE_REFRESH_DELAY);
  }

  @action
  stopScheduleRefresh() {
    if (this.scheduleTimer !== null && typeof window !== "undefined") {
      window.clearTimeout(this.scheduleTimer);
      this.scheduleTimer = null;
    }
  }

  @action
  startAutoplay() {
    this.stopAutoplay();
    if (
      !this.hasMultipleBanners ||
      this.pointerInside ||
      this.focusWithin ||
      this.userPaused ||
      this.reducedMotion ||
      typeof window === "undefined"
    ) {
      return;
    }
    this.timer = window.setInterval(() => this.next(), AUTOPLAY_DELAY);
  }

  @action
  stopAutoplay() {
    if (this.timer !== null && typeof window !== "undefined") {
      window.clearInterval(this.timer);
      this.timer = null;
    }
  }

  @action
  setPointerInside(value) {
    this.pointerInside = value;
    if (value) {
      this.stopAutoplay();
    } else {
      this.startAutoplay();
    }
  }

  @action
  focusIn() {
    this.focusWithin = true;
    this.stopAutoplay();
  }

  @action
  toggleAutoplay() {
    this.userPaused = !this.userPaused;
    if (this.userPaused) {
      this.stopAutoplay();
    } else {
      this.startAutoplay();
    }
  }

  @action
  next() {
    const count = this.visibleBanners.length;
    if (count > 1) {
      this.moveTo((this.currentIndex + 1) % count, "forward");
    }
  }

  @action
  previous() {
    const count = this.visibleBanners.length;
    if (count > 1) {
      this.moveTo((this.currentIndex - 1 + count) % count, "backward");
    }
  }

  @action
  select(index) {
    if (this.visibleBanners[index] && index !== this.currentIndex) {
      this.moveTo(index, index > this.currentIndex ? "forward" : "backward");
    }
  }

  moveTo(index, direction) {
    if (this.reducedMotion) {
      this.clearTransition();
    } else {
      this.previousBanner = this.currentBanner;
      this.previousNumber = this.currentNumber;
      this.transitionDirection = direction;
      this.transitionSequence += 1;
    }
    this.currentIndex = index;
  }

  clearTransition() {
    this.previousBanner = undefined;
    this.previousNumber = undefined;
    this.transitionDirection = undefined;
  }

  @action
  finishTransition(event) {
    if (event.target === event.currentTarget) {
      this.clearTransition();
    }
  }

  @action
  handleKeydown(event) {
    if (event.key === "ArrowRight") {
      event.preventDefault();
      this.next();
    } else if (event.key === "ArrowLeft") {
      event.preventDefault();
      this.previous();
    } else if (event.key === "Home") {
      event.preventDefault();
      this.select(0);
    } else if (event.key === "End") {
      event.preventDefault();
      this.select(this.visibleBanners.length - 1);
    }
  }

  @action
  handleFocusout(event) {
    if (!event.currentTarget.contains(event.relatedTarget)) {
      this.focusWithin = false;
      this.startAutoplay();
    }
  }

  matchesRoute(banner) {
    if (banner.page_scope === "all" || banner.page_scope === this.routeScope) {
      return true;
    }
    // The homepage (routeScope === "home") is also a topic-list page, so a
    // banner scoped to `discovery` must still show on the homepage.
    return this.routeScope === "home" && banner.page_scope === "discovery";
  }

  <template>
    <span
      class="dbc-banner-carousel__anchor"
      aria-hidden="true"
      {{didInsert this.setup}}
      {{willDestroy this.teardown}}
    ></span>
    {{#if this.shouldRender}}
      <section
        class="dbc-banner-carousel"
        role="region"
        aria-roledescription="carousel"
        aria-label={{i18n "discourse_banner_carousel.carousel_label"}}
        tabindex="0"
        {{on "keydown" this.handleKeydown}}
        {{on "mouseenter" (fn this.setPointerInside true)}}
        {{on "mouseleave" (fn this.setPointerInside false)}}
        {{on "focusin" this.focusIn}}
        {{on "focusout" this.handleFocusout}}
      >
        <div
          class="dbc-banner-carousel__viewport
            {{this.animationSettingsClass}}
            {{this.transitionClass}}"
          aria-live={{this.announcementMode}}
        >
          <div
            class="dbc-banner-carousel__layer --incoming"
            {{on "animationend" this.finishTransition}}
          >
            {{#if this.currentBanner.target_url}}
              <a
                class="dbc-banner-carousel__link"
                href={{this.currentBanner.target_url}}
              >
                <BannerCarouselSlide
                  @banner={{this.currentBanner}}
                  @number={{this.currentNumber}}
                  @total={{this.visibleBanners.length}}
                />
              </a>
            {{else}}
              <BannerCarouselSlide
                @banner={{this.currentBanner}}
                @number={{this.currentNumber}}
                @total={{this.visibleBanners.length}}
              />
            {{/if}}
          </div>

          {{#if this.previousBanner}}
            <div
              class="dbc-banner-carousel__layer --outgoing"
              aria-hidden="true"
            >
              <BannerCarouselSlide
                @banner={{this.previousBanner}}
                @number={{this.previousNumber}}
                @total={{this.visibleBanners.length}}
              />
            </div>
          {{/if}}
        </div>

        {{#if this.hasMultipleBanners}}
          <div class="dbc-banner-carousel__controls">
            {{#unless this.reducedMotion}}
              <DButton
                class="dbc-banner-carousel__autoplay"
                @icon={{if this.userPaused "play" "pause"}}
                @ariaLabel={{if
                  this.userPaused
                  "discourse_banner_carousel.play"
                  "discourse_banner_carousel.pause"
                }}
                @action={{this.toggleAutoplay}}
              />
            {{/unless}}
            <DButton
              class="dbc-banner-carousel__arrow"
              @icon="chevron-left"
              @ariaLabel="discourse_banner_carousel.previous"
              @action={{this.previous}}
            />
            <div class="dbc-banner-carousel__dots">
              {{#each this.numberedVisibleBanners as |item index|}}
                <button
                  class="dbc-banner-carousel__dot
                    {{if (eq index this.currentIndex) 'dbc-is-active'}}"
                  type="button"
                  aria-current={{if
                    (eq index this.currentIndex)
                    "true"
                    "false"
                  }}
                  aria-label={{i18n
                    "discourse_banner_carousel.slide"
                    number=item.number
                  }}
                  {{on "click" (fn this.select index)}}
                ></button>
              {{/each}}
            </div>
            <DButton
              class="dbc-banner-carousel__arrow"
              @icon="chevron-right"
              @ariaLabel="discourse_banner_carousel.next"
              @action={{this.next}}
            />
          </div>
        {{/if}}
      </section>
    {{/if}}
  </template>
}
