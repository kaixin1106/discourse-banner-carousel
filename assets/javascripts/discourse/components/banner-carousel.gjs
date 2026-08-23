import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import willDestroy from "@ember/render-modifiers/modifiers/will-destroy";
import { service } from "@ember/service";
import { htmlSafe } from "@ember/template";
import { ajax } from "discourse/lib/ajax";
import { defaultHomepage } from "discourse/lib/utilities";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import BannerCarouselSlide from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel-slide";
import {
  PRELOAD_ENDPOINT,
  preferredImageUrl,
  takePreloadedBanners,
  warmImageUrl,
  whenPreloadListReady,
} from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-preload";
import { matchesThemeScope } from "discourse/plugins/discourse-banner-carousel/discourse/lib/banner-theme-scope";

// Fallback autoplay delay, kept in sync with the
// discourse_banner_carousel_autoplay_interval site setting default.
export const DEFAULT_AUTOPLAY_SECONDS = 5;
export const MIN_AUTOPLAY_SECONDS = 1;
export const AUTOPLAY_DELAY = DEFAULT_AUTOPLAY_SECONDS * 1000;

// Fallback refresh cadence. Banner changes are pushed live over MessageBus
// (see BANNERS_CHANGED_CHANNEL); this timer only covers a missed message, and
// every refresh revalidates against the endpoint's ETag, so an unchanged
// payload costs an empty 304 instead of a full rebuild.
export const SCHEDULE_REFRESH_DELAY = 300_000;
export const RETRY_DELAY = 5_000;

// The boot preload never blocks app boot; bound how long the carousel's first
// render waits for its list before falling back to its own request.
export const PRELOAD_WAIT_MS = 2_000;

// Keep in sync with BannerCarousel::PublicBannerCache::MESSAGE_CHANNEL.
export const BANNERS_CHANGED_CHANNEL = "/discourse-banner-carousel/changed";

// Transition duration fallbacks, kept in sync with the
// discourse_banner_carousel_animation_duration site setting bounds.
export const DEFAULT_ANIMATION_DURATION = 420;
export const MIN_ANIMATION_DURATION = 150;
export const MAX_ANIMATION_DURATION = 1500;

// Touch drag gesture tuning.
export const DRAG_ACTIVATE_PIXELS = 10;
export const DRAG_COMMIT_MIN_PIXELS = 40;
export const DRAG_COMMIT_RATIO = 0.18;
// How much of the pointer's travel the strip follows. Kept just under 1: the
// layers read as glued to the finger while a hair of weight keeps contact
// from feeling frictionless.
export const DRAG_RESISTANCE = 0.95;

// A release thrown towards the target shortens the settle glide by up to
// MAX_DRAG_MOMENTUM_TRIM, so the landing picks up the finger's momentum
// instead of resetting to a fixed pace. The trim grows with the release
// speed measured in viewport widths per second (DRAG_MOMENTUM_TRIM_RATIO).
export const DRAG_MOMENTUM_TRIM_RATIO = 0.35;
export const MAX_DRAG_MOMENTUM_TRIM = 0.4;

// A release faster than this many px/ms counts as a flick and commits even
// below the distance threshold, like the throw gesture of native carousels.
export const FLICK_COMMIT_VELOCITY = 0.6;
// Pointer positions older than this are ignored when estimating flick speed.
export const DRAG_VELOCITY_WINDOW_MS = 120;
// Settle bounds: the release animation scales with the distance still ahead
// of the finger, so a nearly-finished swipe snaps in quickly while an early
// release glides longer instead of snapping.
export const MIN_DRAG_SETTLE_MS = 120;
export const MAX_DRAG_SETTLE_MS = 400;
// Grace past the computed duration before layers swap, so the CSS transition
// finishes visibly even where transitionend never fires (hidden tab, jsdom).
export const DRAG_SETTLE_BUFFER_MS = 60;

// Remembers an explicit user pause across page loads. The key is exported so
// tests can clear the browser storage between cases.
export const PAUSE_STORAGE_KEY = "discourse_banner_carousel_user_paused";

const ANIMATION_MODES = new Set(["overlay", "slide", "fade", "zoom", "none"]);
const ANIMATION_EASINGS = new Set([
  "gentle",
  "smooth",
  "snappy",
  "expo",
  "back",
  "linear",
]);
const COPY_STYLES = new Set(["bar", "scrim"]);
const COPY_POSITIONS = new Set(["bottom_left", "center", "bottom_center"]);
const CONTROL_POSITIONS = new Set(["overlay", "below"]);

// Transition depth tuning, kept in sync with the
// discourse_banner_carousel_parallax_strength site setting bounds. The value
// is the fraction of the layer width by which the image lags behind its own
// layer; the stylesheet derives the matching overscan zoom from it so the
// picture never reveals its frame.
export const DEFAULT_PARALLAX_PERCENT = 22;
export const MIN_PARALLAX_PERCENT = 5;
export const MAX_PARALLAX_PERCENT = 40;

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

// Pure decision helper for the touch swipe gesture so it can be unit tested
// without dispatching pointer events.
export function swipeDecision({ dx, dy, width, velocity = 0 }) {
  const threshold = Math.max(
    DRAG_COMMIT_MIN_PIXELS,
    (width || 0) * DRAG_COMMIT_RATIO
  );
  if (Math.abs(dx) <= Math.abs(dy)) {
    return null;
  }
  if (Math.abs(dx) >= threshold) {
    return dx < 0 ? "forward" : "backward";
  }
  // Flick: a quick release in the dragged direction commits even though the
  // finger travelled less than the distance threshold. Movements at or below
  // the activation distance stay rejected so taps can never page by accident.
  if (
    Math.abs(dx) >= DRAG_ACTIVATE_PIXELS &&
    Math.abs(velocity) >= FLICK_COMMIT_VELOCITY &&
    Math.sign(velocity) === Math.sign(dx)
  ) {
    return dx < 0 ? "forward" : "backward";
  }
  return null;
}

function readStoredPause() {
  try {
    return window.localStorage.getItem(PAUSE_STORAGE_KEY) === "1";
  } catch {
    return false;
  }
}

function writeStoredPause(paused) {
  try {
    if (paused) {
      window.localStorage.setItem(PAUSE_STORAGE_KEY, "1");
    } else {
      window.localStorage.removeItem(PAUSE_STORAGE_KEY);
    }
  } catch {
    // Private browsing modes can deny storage access; pausing then simply
    // lasts for the current page only.
  }
}

function numberedBanners(banners) {
  return banners.map((banner, index) => ({ banner, number: index + 1 }));
}

// Pointer events normally carry a monotonic timeStamp; exotic environments
// (some test DOMs) report 0, so fall back to wall time for velocity samples.
function eventClock(event) {
  return typeof event.timeStamp === "number" && event.timeStamp > 0
    ? event.timeStamp
    : Date.now();
}

export default class BannerCarousel extends Component {
  @service router;
  @service siteSettings;
  @service messageBus;

  @tracked banners = [];
  @tracked currentIndex = 0;
  @tracked loading = true;
  @tracked failed = false;
  @tracked userPaused = false;
  @tracked routeName = "";
  @tracked routeURL;
  @tracked previousBanner;
  @tracked previousNumber;
  @tracked transitionDirection;
  @tracked transitionSequence = 0;
  @tracked autoplaying = false;
  // Counts every genuine autoplay start (initial load included). Its parity
  // is bound on the dots container as data-autoplay-run so the stylesheet can
  // alternate the progress animation's name on each resume; replaying an
  // unchanged animation name on touch engines does not reliably restart it.
  @tracked autoplayRun = 0;
  @tracked dragOffset = 0;
  @tracked dragActive = false;
  @tracked dragSettling = false;
  @tracked dragSettleDuration = 0;
  @tracked dragUnderBanner;
  @tracked dragUnderNumber = 0;
  @tracked dragUnderOffset = 0;

  timer = null;
  scheduleTimer = null;
  settleTimer = null;
  dragFrame = null;
  reducedMotion = false;
  requestToken = 0;
  destroyed = false;
  // True once `banners` holds the full active list (boot preload or a
  // preload=1 fetch), which makes route switching a pure local re-filter.
  hasFullList = false;
  loadedOnce = false;
  serverDigest = null;
  dragPointerId = null;
  dragStartX = null;
  dragStartY = null;
  dragTargetIndex = 0;
  pendingDragDx = 0;
  // Viewport width captured at activation; drives the off-screen parking
  // spot of the waiting slide and the proportional settle duration.
  dragWidth = 0;
  // Which side the waiting slide enters from: +1 means it waits on the right
  // (a forward drag), -1 on the left. Both travelling layers share one delta
  // so they move as a continuous strip under the finger.
  dragUnderSide = 1;
  // Recent pointer positions for the flick velocity estimate.
  dragSamples = [];
  // Pending settle outcome, applied only once the release motion has ended.
  settleCommit = false;
  settleTargetIndex = 0;
  // Set after a real drag so the click that follows the lift can be swallowed
  // instead of opening the banner link underneath the finger.
  dragClickGuarded = false;

  constructor() {
    super(...arguments);
    this.userPaused = readStoredPause();
    // The router fires this after every settled transition, including the
    // initial boot transition. didInsert can run before that transition has
    // settled (currentRoute/currentRouteName are still empty), so listening
    // here guarantees we always fetch with the real route instead of the
    // catch-all "all" scope.
    this.router.on("routeDidChange", this, this.onRouteChange);
    if (typeof document !== "undefined") {
      document.addEventListener(
        "visibilitychange",
        this.onVisibilityChange
      );
    }
    // Admin edits push a nudge on this channel; open tabs refresh immediately
    // instead of waiting for the fallback poll. Guarded so exotic embedding
    // environments without the service degrade to polling only.
    this.messageBus?.subscribe?.(
      BANNERS_CHANGED_CHANNEL,
      this.onBannersChanged
    );
  }

  get currentBanner() {
    return this.visibleBanners[this.currentIndex] || this.visibleBanners[0];
  }

  get currentNumber() {
    return this.currentBanner ? this.currentIndex + 1 : 0;
  }

  get announcementMode() {
    // Announce slide changes politely only while the visitor has rotation
    // paused; otherwise the carousel is decorative background motion.
    return this.userPaused ? "polite" : "off";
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
    // Like route scoping, theme scoping is resolved locally: the full active
    // list already carries every banner's theme_ids, and the active interface
    // theme only changes with a full page reload.
    return this.banners.filter(
      (banner) => this.matchesRoute(banner) && matchesThemeScope(banner)
    );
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
    if (
      !this.transitionDirection ||
      this.reducedMotion ||
      this.animationMode === "none"
    ) {
      return "";
    }

    const sequence = this.transitionSequence % 2 === 0 ? "even" : "odd";
    return `dbc-is-${this.transitionDirection} dbc-transition-${sequence}`;
  }

  // Direction of an in-progress gesture: the neighbour waits on this side of
  // the strip, so the travelling banner casts its shadow towards it. Reuses
  // the transition direction classes; the two never apply at once because a
  // drag starts by clearing any in-flight transition.
  get dragDirectionClass() {
    if (!this.dragActive && !this.dragSettling) {
      return "";
    }
    return this.dragUnderSide === 1 ? "dbc-is-forward" : "dbc-is-backward";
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

  get copyStyle() {
    const style = this.siteSettings.discourse_banner_carousel_copy_style;
    return COPY_STYLES.has(style) ? style : "bar";
  }

  get copyPosition() {
    const position =
      this.siteSettings.discourse_banner_carousel_copy_position;
    return COPY_POSITIONS.has(position) ? position : "bottom_left";
  }

  get copySettingsClass() {
    return `dbc-copy-${this.copyStyle} dbc-pos-${this.copyPosition}`;
  }

  get kenBurnsClass() {
    return this.siteSettings.discourse_banner_carousel_ken_burns
      ? "dbc-ken-burns"
      : "";
  }

  // Parallax slide depth: lets the slide image lag behind its travelling
  // layer so foreground and background move at different speeds.
  get parallaxClass() {
    return this.siteSettings.discourse_banner_carousel_parallax
      ? "dbc-parallax"
      : "";
  }

  // Directional edge shadow cast by the travelling banner onto the one
  // beneath it; the stylesheet scopes it to horizontal modes only.
  get edgeShadowClass() {
    return this.siteSettings.discourse_banner_carousel_edge_shadow
      ? "dbc-edge-shadow"
      : "";
  }

  // Controls live either as a frosted pill overlaid on the image (default)
  // or as the classic strip below the banner.
  get controlsPosition() {
    const position =
      this.siteSettings.discourse_banner_carousel_controls_position;
    return CONTROL_POSITIONS.has(position) ? position : "overlay";
  }

  get controlsPositionClass() {
    return `dbc-controls-${this.controlsPosition}`;
  }

  get parallaxStrength() {
    const value = Number(
      this.siteSettings.discourse_banner_carousel_parallax_strength
    );
    if (!Number.isFinite(value)) {
      return DEFAULT_PARALLAX_PERCENT / 100;
    }
    return (
      Math.min(MAX_PARALLAX_PERCENT, Math.max(MIN_PARALLAX_PERCENT, value)) /
      100
    );
  }

  get animationDuration() {
    const duration = Number(
      this.siteSettings.discourse_banner_carousel_animation_duration
    );
    if (!Number.isFinite(duration)) {
      return DEFAULT_ANIMATION_DURATION;
    }
    return Math.min(
      MAX_ANIMATION_DURATION,
      Math.max(MIN_ANIMATION_DURATION, duration)
    );
  }

  // Custom properties consumed by the stylesheet: the transition duration and
  // the autoplay interval (used by the Ken Burns zoom and the dot progress),
  // plus the parallax depth fraction (image lag and its overscan zoom). While
  // a release settle runs, the proportional settle duration joins them.
  get viewportStyle() {
    const settle =
      this.dragSettling && this.dragSettleDuration > 0
        ? ` --dbc-drag-settle-duration: ${this.dragSettleDuration}ms;`
        : "";
    return htmlSafe(
      `--dbc-animation-duration: ${this.animationDuration}ms; --dbc-autoplay-delay: ${this.autoplayDelay}ms; --dbc-parallax: ${this.parallaxStrength};${settle}`
    );
  }

  // The controls row is a SIBLING of the viewport, not a descendant, so it
  // cannot inherit the viewport's custom properties. The section carries the
  // autoplay delay itself so the dot progress animation paces the configured
  // interval instead of falling back to its default.
  get sectionStyle() {
    return htmlSafe(`--dbc-autoplay-delay: ${this.autoplayDelay}ms;`);
  }

  // While a finger drags or a release settles, both travelling layers are
  // positioned directly instead of by keyframes.
  get incomingLayerStyle() {
    if (!this.dragActive && !this.dragSettling) {
      return undefined;
    }
    return htmlSafe(`transform: translate3d(${this.dragOffset}px, 0, 0);`);
  }

  get dragUnderLayerStyle() {
    if (!this.dragUnderBanner) {
      return undefined;
    }
    return htmlSafe(`transform: translate3d(${this.dragUnderOffset}px, 0, 0);`);
  }

  get autoplayDelay() {
    const seconds = Number(
      this.siteSettings.discourse_banner_carousel_autoplay_interval
    );
    if (!Number.isFinite(seconds) || seconds < MIN_AUTOPLAY_SECONDS) {
      return AUTOPLAY_DELAY;
    }
    return seconds * 1000;
  }

  // Parity of the autoplay run counter, consumed by the stylesheet to pick
  // which of the two identical progress keyframe sets the active dot's fill
  // animates with (see dbc-dot-progress-alt in the stylesheet).
  get autoplayRunState() {
    return this.autoplayRun % 2 === 1 ? "odd" : "even";
  }

  @action
  loadBanners() {
    if (
      this.routeName === this.router.currentRouteName &&
      this.routeURL === this.router.currentURL
    ) {
      // A routeDidChange that settled between construction and insertion has
      // already requested banners for this exact route state.
      return;
    }
    return this.requestBanners(this.router.currentRoute);
  }

  async requestBanners(
    routeInfo,
    { background = false, bustCache = false } = {}
  ) {
    if (this.destroyed) {
      return;
    }

    const requestToken = ++this.requestToken;
    const previousBannerId = background ? this.currentBanner?.id : null;
    this.stopAutoplay();
    this.stopScheduleRefresh();
    this.resetDrag();
    this.loading = !background;
    if (!background) {
      this.failed = false;
    }
    this.routeName = routeInfo?.name || this.router.currentRouteName || "";
    this.routeURL = this.router.currentURL;
    this.reducedMotion =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

    if (this.isAdminRoute) {
      // The template hides the carousel on admin routes; keep the loaded list
      // so returning to a content route does not need a refetch.
      this.stopAutoplay();
      this.loading = false;
      return;
    }

    // During app boot the router may not have settled yet: both currentRoute
    // and currentRouteName can be empty. Requesting now would be wasted work
    // while the real scope is still unknown. Wait for the first routeDidChange
    // instead (the constructor subscription calls onRouteChange once the real
    // route is known).
    if (!this.routeName) {
      this.loading = false;
      return;
    }

    // The boot preload (see api-initializers/banner-carousel-preload) warms
    // the browser cache while the splash screen is still visible. Use its
    // banner list when available so the first render needs no extra request.
    // The preload never blocks app boot, but this first load gives an
    // in-flight preload list a bounded window (PRELOAD_WAIT_MS) so warm starts
    // stay deterministic without ever stalling behind a hung request; a failed
    // or absent preload simply falls through to the regular fetch below.
    let preloaded = !background ? takePreloadedBanners() : null;
    if (!preloaded && !background) {
      await Promise.race([
        whenPreloadListReady(),
        new Promise((resolve) => window.setTimeout(resolve, PRELOAD_WAIT_MS)),
      ]);
      if (requestToken !== this.requestToken || this.destroyed) {
        return;
      }
      preloaded = takePreloadedBanners();
    }
    if (preloaded) {
      this.applyLoadedBanners(preloaded, previousBannerId);
      this.startAutoplay();
      this.scheduleRefresh();
      return;
    }

    try {
      // Always fetch the full active list: route scoping happens locally (see
      // matchesRoute), so navigating between pages never waits on the network.
      // A MessageBus nudge carries a cache-busting timestamp because the
      // response's max-age may otherwise keep serving the pre-change payload
      // from the browser's local cache; regular polls keep the conditional
      // request path.
      const data = bustCache
        ? { preload: "1", t: Date.now() }
        : { preload: "1" };
      const response = await ajax(PRELOAD_ENDPOINT, { data });
      if (requestToken !== this.requestToken) {
        return;
      }
      this.serverDigest = response?.digest ?? null;
      this.applyLoadedBanners(
        Array.isArray(response?.banners) ? response.banners : [],
        previousBannerId
      );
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

  applyLoadedBanners(list, previousBannerId) {
    this.failed = false;
    this.banners = list;
    this.hasFullList = true;
    this.loadedOnce = true;
    const preservedIndex = this.visibleBanners.findIndex(
      (banner) => banner.id === previousBannerId
    );
    this.clearTransition();
    this.currentIndex = preservedIndex >= 0 ? preservedIndex : 0;
    this.loading = false;
    this.scheduleNextSlideWarm();
  }

  @action
  onBannersChanged(message) {
    if (this.destroyed || this.isAdminRoute || !this.loadedOnce) {
      return;
    }
    if (message?.digest && message.digest === this.serverDigest) {
      // This tab already renders the newest payload.
      return;
    }
    this.requestBanners(this.router.currentRoute, {
      background: true,
      bustCache: true,
    });
  }

  @action
  onRouteChange() {
    if (
      this.routeName === this.router.currentRouteName &&
      this.routeURL === this.router.currentURL
    ) {
      // The route state hasn't changed since the last fetch — didInsert or a
      // previous routeDidChange handler already loaded the right banners.
      return;
    }
    if (this.hasFullList) {
      // The full active list is already in memory: switching scopes is a pure
      // local re-filter with zero network cost and no loading flash.
      this.applyRouteLocally();
      return;
    }
    this.requestBanners(this.router.currentRoute, {
      background: this.loadedOnce,
    });
  }

  applyRouteLocally() {
    const currentBannerId = this.currentBanner?.id;
    this.stopAutoplay();
    this.resetDrag();
    this.routeName = this.router.currentRouteName || "";
    this.routeURL = this.router.currentURL;
    this.reducedMotion =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    this.clearTransition();
    if (this.isAdminRoute) {
      this.stopAutoplay();
      return;
    }
    const preservedIndex = this.visibleBanners.findIndex(
      (banner) => banner.id === currentBannerId
    );
    this.currentIndex = preservedIndex >= 0 ? preservedIndex : 0;
    this.startAutoplay();
    this.scheduleNextSlideWarm();
  }

  // Keeps the NEXT slide's image warm whenever the visible set or position
  // changes, so autoplay transitions are always instant without speculatively
  // downloading the whole deck. Skipped entirely for data-saver users.
  scheduleNextSlideWarm() {
    if (typeof window === "undefined" || this.destroyed) {
      return;
    }
    const warm = () => {
      if (this.destroyed) {
        return;
      }
      const banners = this.visibleBanners;
      if (banners.length < 2) {
        return;
      }
      warmImageUrl(preferredImageUrl(banners[(this.currentIndex + 1) % banners.length]));
    };
    if (typeof window.requestIdleCallback === "function") {
      window.requestIdleCallback(warm);
    } else {
      window.setTimeout(warm, 50);
    }
  }

  @action
  warmDotTarget(index) {
    // Manual dot navigation can jump past the warmed next slide; hovering or
    // pressing a dot warms its target so the jump is still instant.
    const target = this.visibleBanners[index];
    if (target) {
      warmImageUrl(preferredImageUrl(target));
    }
  }

  @action
  onVisibilityChange() {
    if (this.destroyed || typeof document === "undefined") {
      return;
    }
    if (document.hidden) {
      // Hidden tabs must not burn battery on autoplay timers or background
      // polling; both resume from the normal cadence when the tab returns.
      this.stopAutoplay();
      this.stopScheduleRefresh();
    } else if (!this.isAdminRoute && this.routeName) {
      // Refresh once immediately so banners changed while hidden show up
      // right away; the background request also restarts autoplay and the
      // refresh cadence when it settles.
      this.requestBanners(this.router.currentRoute, { background: true });
    }
  }

  @action
  teardown() {
    this.router.off("routeDidChange", this, this.onRouteChange);
    if (typeof document !== "undefined") {
      document.removeEventListener(
        "visibilitychange",
        this.onVisibilityChange
      );
    }
    this.messageBus?.unsubscribe?.(
      BANNERS_CHANGED_CHANNEL,
      this.onBannersChanged
    );
    this.destroyed = true;
    this.requestToken += 1;
    this.stopAutoplay();
    this.stopScheduleRefresh();
    this.resetDrag();
  }

  @action
  scheduleRefresh() {
    this.stopScheduleRefresh();
    if (this.destroyed || this.isAdminRoute || typeof window === "undefined") {
      return;
    }

    // After a failed foreground load nothing is visible, so retry quickly
    // instead of waiting for the fallback interval. Once a retry succeeds,
    // this.failed is cleared and the normal MessageBus-plus-fallback cadence
    // takes over.
    const delay = this.failed ? RETRY_DELAY : SCHEDULE_REFRESH_DELAY;
    this.scheduleTimer = window.setTimeout(() => {
      this.scheduleTimer = null;
      this.requestBanners(this.router.currentRoute, { background: true });
    }, delay);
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
      this.userPaused ||
      this.dragActive ||
      this.dragSettling ||
      this.reducedMotion ||
      typeof window === "undefined"
    ) {
      return;
    }
    if (this.autoplaying && this.timer !== null) {
      return;
    }
    this.autoplayRun += 1;
    this.autoplaying = true;
    this.timer = window.setInterval(() => this.next(), this.autoplayDelay);
  }

  @action
  stopAutoplay() {
    if (this.timer !== null && typeof window !== "undefined") {
      window.clearInterval(this.timer);
      this.timer = null;
    }
    // Skip redundant writes: defensive stopAutoplay() calls run on every
    // request cycle, and writing an unchanged tracked property from a
    // render-adjacent path trips Ember's autotracking assertion.
    if (this.autoplaying) {
      this.autoplaying = false;
    }
  }

  @action
  toggleAutoplay() {
    this.userPaused = !this.userPaused;
    writeStoredPause(this.userPaused);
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
    if (this.dragSettling) {
      // A manual jump mid-settle snaps the release to its result first, so
      // two animations never fight over the same layers.
      this.completeDragGesture();
    }
    if (this.reducedMotion || this.animationMode === "none") {
      this.clearTransition();
    } else {
      this.previousBanner = this.currentBanner;
      this.previousNumber = this.currentNumber;
      this.transitionDirection = direction;
      this.transitionSequence += 1;
    }
    this.currentIndex = index;
    // Restart the interval phase so the remaining time matches the freshly
    // reset progress line after manual navigation. startAutoplay() is a
    // no-op when rotation is paused, reduced, or a drag is in progress.
    this.startAutoplay();
    this.scheduleNextSlideWarm();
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
  dragStart(event) {
    // Touch and pen only: a mouse drag would fight with text selection and
    // link clicks on desktop.
    if (event.pointerType === "mouse") {
      return;
    }
    if (!this.hasMultipleBanners || this.destroyed) {
      return;
    }
    if (this.dragPointerId !== null) {
      return;
    }
    // Touching down mid-settle snaps the previous release to its result so
    // the new gesture always starts from rest with clean layer state.
    if (this.dragSettling) {
      this.completeDragGesture();
    }
    this.dragPointerId = event.pointerId;
    this.dragStartX = event.clientX;
    this.dragStartY = event.clientY;
    this.dragWidth = 0;
    this.dragSamples = [{ t: eventClock(event), x: event.clientX }];
  }

  @action
  dragMove(event) {
    if (this.dragPointerId === null || event.pointerId !== this.dragPointerId) {
      return;
    }
    const dx = event.clientX - this.dragStartX;
    const dy = event.clientY - this.dragStartY;

    this.recordDragSample(event);

    if (!this.dragActive) {
      // Activate on a clearly horizontal intent so vertical page scrolling
      // keeps working (the viewport also declares touch-action: pan-y).
      if (
        Math.abs(dx) <= DRAG_ACTIVATE_PIXELS ||
        Math.abs(dx) <= Math.abs(dy) * 1.2
      ) {
        return;
      }
      const count = this.visibleBanners.length;
      if (count < 2) {
        this.resetDrag();
        return;
      }
      // Stop any in-flight transition so the layers answer the finger
      // immediately instead of finishing their keyframes first.
      this.clearTransition();
      const forward = dx < 0;
      const width = event.currentTarget?.getBoundingClientRect?.().width || 0;
      const targetIndex = forward
        ? (this.currentIndex + 1) % count
        : (this.currentIndex - 1 + count) % count;
      this.dragActive = true;
      this.dragWidth = width;
      // The waiting slide parks just off-screen on the side it will enter
      // from, then travels glued to the dragged one.
      this.dragUnderSide = forward ? 1 : -1;
      this.dragUnderOffset = (forward ? 1 : -1) * width;
      this.dragTargetIndex = targetIndex;
      this.dragUnderBanner = this.visibleBanners[targetIndex];
      this.dragUnderNumber = targetIndex + 1;
      this.stopAutoplay();
    }

    // Coalesce the movement into the next animation frame; the tracked
    // offsets themselves are untouched here so intermediate pointer events
    // cause no re-renders.
    this.scheduleDragOffset(dx);
  }

  // Keeps a short window of recent pointer positions so the release can tell
  // a deliberate flick from a slow drag.
  recordDragSample(event) {
    const samples = this.dragSamples;
    const now = eventClock(event);
    samples.push({ t: now, x: event.clientX });
    const cutoff = now - DRAG_VELOCITY_WINDOW_MS;
    while (samples.length > 2 && samples[0].t < cutoff) {
      samples.shift();
    }
  }

  dragVelocity() {
    const samples = this.dragSamples;
    if (samples.length < 2) {
      return 0;
    }
    const first = samples[0];
    const last = samples[samples.length - 1];
    const dt = last.t - first.t;
    if (dt <= 0) {
      return 0;
    }
    return (last.x - first.x) / dt;
  }

  // Pointer moves fire far more often than frames; coalesce them so the
  // tracked offsets (and therefore the re-render) update at most once per
  // animation frame instead of once per pointermove event.
  scheduleDragOffset(dx) {
    this.pendingDragDx = dx;
    if (this.dragFrame === null && typeof window !== "undefined") {
      this.dragFrame = window.requestAnimationFrame(() => {
        this.dragFrame = null;
        if (this.dragPointerId === null || this.destroyed) {
          return;
        }
        // One shared delta drives both layers so they travel in lockstep as
        // a continuous strip, like a native film-strip carousel.
        const offset = this.pendingDragDx * DRAG_RESISTANCE;
        this.dragOffset = offset;
        this.dragUnderOffset = this.dragUnderSide * this.dragWidth + offset;
      });
    }
  }

  cancelDragFrame() {
    if (this.dragFrame !== null && typeof window !== "undefined") {
      window.cancelAnimationFrame(this.dragFrame);
      this.dragFrame = null;
    }
  }

  @action
  dragEnd(event) {
    if (this.dragPointerId === null || event.pointerId !== this.dragPointerId) {
      return;
    }
    this.cancelDragFrame();
    this.recordDragSample(event);
    // Apply the last observed movement synchronously so the commit decision
    // sees the exact finger position even if its frame was still pending.
    const offset = this.pendingDragDx * DRAG_RESISTANCE;
    this.dragOffset = offset;
    this.dragUnderOffset = this.dragUnderSide * this.dragWidth + offset;
    const wasActive = this.dragActive;
    const targetIndex = this.dragTargetIndex;
    this.dragPointerId = null;
    this.dragStartX = null;
    this.dragStartY = null;
    this.dragActive = false;

    if (!wasActive) {
      return;
    }

    // A real horizontal drag happened: swallow the click browsers fire right
    // after the lift so a swipe never opens the banner link underneath.
    this.dragClickGuarded = true;

    const width =
      event.currentTarget?.getBoundingClientRect?.().width || this.dragWidth;
    const direction = offset < 0 ? "forward" : "backward";
    // A gesture that reversed past its starting point springs back instead of
    // committing towards the neighbour picked at activation time.
    const sameIntent = (direction === "forward") === (this.dragUnderSide === 1);
    const commits =
      sameIntent &&
      swipeDecision({
        dx: offset,
        dy: 0,
        width,
        velocity: this.dragVelocity(),
      }) === direction &&
      targetIndex !== this.currentIndex;

    this.beginDragSettle({ commits, targetIndex, direction });
  }

  // Release: ease both travelling layers to their resting position instead of
  // snapping. On a commit the dragged banner glides fully off while the
  // waiting one arrives at rest; otherwise everything springs back. The slide
  // swap happens only once the motion has ended, so no frame ever jumps.
  beginDragSettle({ commits, targetIndex, direction }) {
    this.settleCommit = commits;
    this.settleTargetIndex = targetIndex;
    const exit = (direction === "forward" ? -1 : 1) * this.dragWidth;
    const park = this.dragUnderSide * this.dragWidth;
    const toOffset = commits ? exit : 0;
    const toUnderOffset = commits ? 0 : park;

    if (this.reducedMotion || this.animationMode === "none") {
      // Respect reduced motion and disabled animations: land instantly.
      this.dragOffset = toOffset;
      this.dragUnderOffset = toUnderOffset;
      this.completeDragGesture();
      return;
    }

    // Scale the duration to the distance still ahead: a flick that already
    // covered most of the width snaps in fast, an early release glides. A
    // release thrown towards the target trims that glide further, so the
    // landing carries the finger's momentum instead of resetting to a fixed
    // pace; slow or opposing releases keep the full, calm ease.
    const travel = Math.max(
      Math.abs(toOffset - this.dragOffset),
      Math.abs(toUnderOffset - this.dragUnderOffset)
    );
    const fraction =
      this.dragWidth > 0 ? Math.min(1, travel / this.dragWidth) : 0.55;
    const velocity = this.dragVelocity();
    const momentumAligned =
      commits && velocity !== 0 && (direction === "forward") === velocity < 0;
    // Velocity arrives in px/ms; express it as viewport widths per second so
    // the trim reads the same on every screen size.
    const momentum = momentumAligned
      ? Math.min(
          MAX_DRAG_MOMENTUM_TRIM,
          ((Math.abs(velocity) * 1000) / (this.dragWidth || 1)) *
            DRAG_MOMENTUM_TRIM_RATIO
        )
      : 0;
    this.dragSettleDuration = Math.round(
      (MIN_DRAG_SETTLE_MS +
        (MAX_DRAG_SETTLE_MS - MIN_DRAG_SETTLE_MS) * fraction) *
        (1 - momentum)
    );
    this.dragSettling = true;
    this.dragOffset = toOffset;
    this.dragUnderOffset = toUnderOffset;
    // The timeout is the authoritative finalizer (it fires even when
    // transitionend is swallowed by a hidden tab); the transitionend handler
    // on the travelling layer simply lands earlier when available.
    this.settleTimer = window.setTimeout(() => {
      this.settleTimer = null;
      this.completeDragGesture();
    }, this.dragSettleDuration + DRAG_SETTLE_BUFFER_MS);
  }

  // Lands the pending settle exactly once: swaps the deck on a commit, drops
  // the travelling layers, and resumes autoplay. Extra invocations from the
  // timer, transitionend, or an interruption are no-ops.
  completeDragGesture() {
    this.cancelSettleTimer();
    this.dragSettling = false;
    if (this.settleCommit && this.settleTargetIndex !== this.currentIndex) {
      this.clearTransition();
      this.currentIndex = this.settleTargetIndex;
      this.scheduleNextSlideWarm();
    }
    this.settleCommit = false;
    this.settleTargetIndex = 0;
    this.dragOffset = 0;
    this.dragUnderOffset = 0;
    this.dragUnderBanner = undefined;
    this.dragUnderNumber = 0;
    this.dragUnderSide = 1;
    this.dragWidth = 0;
    this.dragSamples = [];
    this.startAutoplay();
  }

  cancelSettleTimer() {
    if (this.settleTimer !== null && typeof window !== "undefined") {
      window.clearTimeout(this.settleTimer);
      this.settleTimer = null;
    }
  }

  @action
  onDragSettleEnd(event) {
    if (
      !this.dragSettling ||
      event.target !== event.currentTarget ||
      event.propertyName !== "transform"
    ) {
      return;
    }
    // The release transition really finished: land without waiting for the
    // fallback timeout.
    this.completeDragGesture();
  }

  @action
  swallowClickAfterDrag(event) {
    if (!this.dragClickGuarded) {
      return;
    }
    // Consume exactly the one click that follows a drag; plain taps pass.
    this.dragClickGuarded = false;
    event.preventDefault();
    event.stopPropagation();
  }

  resetDrag() {
    this.cancelDragFrame();
    this.cancelSettleTimer();
    this.dragPointerId = null;
    this.dragStartX = null;
    this.dragStartY = null;
    this.dragTargetIndex = 0;
    this.dragActive = false;
    this.dragSettling = false;
    this.dragSettleDuration = 0;
    this.settleCommit = false;
    this.settleTargetIndex = 0;
    this.dragOffset = 0;
    this.pendingDragDx = 0;
    this.dragUnderOffset = 0;
    this.dragUnderSide = 1;
    this.dragWidth = 0;
    this.dragSamples = [];
    this.dragUnderBanner = undefined;
    this.dragUnderNumber = 0;
    this.dragClickGuarded = false;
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
      {{didInsert this.loadBanners}}
      {{willDestroy this.teardown}}
    ></span>
    {{#if this.shouldRender}}
      <section
        class="dbc-banner-carousel
          {{this.controlsPositionClass}}
          {{if this.autoplaying 'dbc-is-autoplaying'}}
          {{if this.userPaused 'dbc-is-user-paused'}}"
        role="region"
        aria-roledescription="carousel"
        aria-label={{i18n "discourse_banner_carousel.carousel_label"}}
        tabindex="0"
        style={{this.sectionStyle}}
        {{on "keydown" this.handleKeydown}}
      >
        <div
          class="dbc-banner-carousel__viewport
            {{this.animationSettingsClass}}
            {{this.copySettingsClass}}
            {{this.kenBurnsClass}}
            {{this.parallaxClass}}
            {{this.edgeShadowClass}}
            {{this.transitionClass}}
            {{this.dragDirectionClass}}
            {{if this.dragActive 'dbc-is-dragging'}}
            {{if this.dragSettling 'dbc-is-settling'}}"
          style={{this.viewportStyle}}
          aria-live={{this.announcementMode}}
          {{on "pointerdown" this.dragStart}}
          {{on "pointermove" this.dragMove}}
          {{on "pointerup" this.dragEnd}}
          {{on "pointercancel" this.dragEnd}}
          {{on "click" this.swallowClickAfterDrag}}
        >
          <div
            class="dbc-banner-carousel__layer --incoming"
            style={{this.incomingLayerStyle}}
            {{on "animationend" this.finishTransition}}
            {{on "transitionend" this.onDragSettleEnd}}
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

          {{#if this.dragUnderBanner}}
            <div
              class="dbc-banner-carousel__layer --under"
              style={{this.dragUnderLayerStyle}}
              aria-hidden="true"
            >
              <BannerCarouselSlide
                @banner={{this.dragUnderBanner}}
                @number={{this.dragUnderNumber}}
                @total={{this.visibleBanners.length}}
              />
            </div>
          {{/if}}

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
            <div
              class="dbc-banner-carousel__dots"
              data-autoplay-run={{this.autoplayRunState}}
            >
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
                  {{on "pointerenter" (fn this.warmDotTarget index)}}
                  {{on "pointerdown" (fn this.warmDotTarget index)}}
                  {{on "click" (fn this.select index)}}
                ><span
                    class="dbc-banner-carousel__dot-fill"
                    aria-hidden="true"
                  ></span></button>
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
