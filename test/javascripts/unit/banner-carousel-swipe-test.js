import { module, test } from "qunit";
import {
  DRAG_COMMIT_MIN_PIXELS,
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
});
