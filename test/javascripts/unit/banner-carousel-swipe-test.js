import { module, test } from "qunit";
import {
  DRAG_COMMIT_MIN_PIXELS,
  FLICK_COMMIT_VELOCITY,
  swipeDecision,
} from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-carousel";

module("Unit | BannerCarousel | swipe-decision", function () {
  test("commits past the distance threshold in the dragged direction", function (assert) {
    assert.strictEqual(swipeDecision({ dx: -200, dy: 0, width: 800 }), "forward");
    assert.strictEqual(swipeDecision({ dx: 200, dy: 0, width: 800 }), "backward");
  });

  test("respects the pixel floor on narrow viewports", function (assert) {
    // 18% of a tiny width is below the absolute pixel floor.
    assert.strictEqual(
      swipeDecision({ dx: -(DRAG_COMMIT_MIN_PIXELS - 1), dy: 0, width: 10 }),
      null
    );
    assert.strictEqual(
      swipeDecision({ dx: -DRAG_COMMIT_MIN_PIXELS, dy: 0, width: 10 }),
      "forward"
    );
  });

  test("requires the relative width threshold on wide viewports", function (assert) {
    // 18% of 1000px is 180px; a 150px drag stays under it.
    assert.strictEqual(swipeDecision({ dx: -150, dy: 0, width: 1000 }), null);
    assert.strictEqual(swipeDecision({ dx: -180, dy: 0, width: 1000 }), "forward");
  });

  test("rejects vertical intent and zero movement", function (assert) {
    assert.strictEqual(swipeDecision({ dx: -300, dy: 400, width: 800 }), null);
    assert.strictEqual(swipeDecision({ dx: 0, dy: 0, width: 800 }), null);
    assert.strictEqual(swipeDecision({ dx: 50, dy: 50, width: 800 }), null);
  });

  test("a fast flick commits even below the distance threshold", function (assert) {
    // Well under the 180px width threshold, but released at flick speed.
    assert.strictEqual(
      swipeDecision({
        dx: -50,
        dy: 2,
        width: 1000,
        velocity: -FLICK_COMMIT_VELOCITY,
      }),
      "forward"
    );
    assert.strictEqual(
      swipeDecision({
        dx: 50,
        dy: 2,
        width: 1000,
        velocity: FLICK_COMMIT_VELOCITY,
      }),
      "backward"
    );
  });

  test("a slow short drag still springs back", function (assert) {
    assert.strictEqual(
      swipeDecision({ dx: -50, dy: 0, width: 1000, velocity: -0.2 }),
      null
    );
    assert.strictEqual(
      swipeDecision({ dx: -50, dy: 0, width: 1000, velocity: 0 }),
      null
    );
  });

  test("a flick against the drag direction never commits", function (assert) {
    // The finger ended left of the start but the recent motion was a strong
    // rightward reversal: no commit either way.
    assert.strictEqual(
      swipeDecision({ dx: -50, dy: 0, width: 1000, velocity: 1.5 }),
      null
    );
  });

  test("tiny movements stay rejected even at flick speed", function (assert) {
    // At or below the activation distance this is a tap, not a swipe.
    assert.strictEqual(
      swipeDecision({ dx: -5, dy: 0, width: 1000, velocity: -3 }),
      null
    );
  });

  test("a vertical flick stays rejected", function (assert) {
    assert.strictEqual(
      swipeDecision({ dx: -60, dy: 90, width: 1000, velocity: -2 }),
      null
    );
  });
});
