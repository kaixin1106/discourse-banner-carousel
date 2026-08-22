import { array, hash } from "@ember/helper";
import { click, fillIn, render, settled } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import selectKit from "discourse/tests/helpers/select-kit-helper";
import BannerForm from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-form";

const THEME_PICKER = ".dbc-admin-banner-form__themes";

module("Integration | Component | BannerForm", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    // The form loads the selectable interface themes itself; components are
    // never offered because visitors cannot browse "under" one.
    pretender.get("/admin/themes.json", () =>
      response({
        themes: [
          { id: 9, name: "Horizon", component: false },
          { id: 5, name: "Awesome", component: false },
          { id: 12, name: "Header component", component: true },
        ],
      })
    );
  });

  test("renders Discourse upload controls and submits relative URLs", async function (assert) {
    let submitted;
    this.save = (values) => (submitted = values);
    this.cancel = () => {};

    await render(
      <template>
        <BannerForm
          @banner={{hash
            title="Initial title"
            subtitle=""
            image_url=""
            mobile_image_url=""
            target_url=""
            alt_text=""
            page_scope="all"
            enabled=true
            blank_image=false
            position=0
          }}
          @saving={{false}}
          @onSave={{this.save}}
          @onCancel={{this.cancel}}
        />
      </template>
    );

    assert.dom("#dbc-banner-desktop-uploader").exists();
    assert.dom("#dbc-banner-mobile-uploader").exists();
    assert.dom("#dbc-banner-image-url").hasAttribute("type", "text");
    assert.dom("#dbc-banner-title").doesNotHaveAttribute("required");
    assert.dom("#dbc-banner-theme-ids").exists();

    await fillIn("#dbc-banner-title", "Updated title");
    await fillIn("#dbc-banner-image-url", "/uploads/default/banner.png");
    await fillIn("#dbc-banner-target-url", "/t/announcements/1");
    await click(".dbc-admin-banner-form .btn-primary");

    assert.strictEqual(submitted.title, "Updated title");
    assert.strictEqual(submitted.image_url, "/uploads/default/banner.png");
    assert.strictEqual(submitted.target_url, "/t/announcements/1");
  });

  test("selects multiple themes and submits their ids", async function (assert) {
    let submitted;
    this.save = (values) => (submitted = values);
    this.cancel = () => {};

    await render(
      <template>
        <BannerForm
          @banner={{hash page_scope="all" enabled=true position=0}}
          @saving={{false}}
          @onSave={{this.save}}
          @onCancel={{this.cancel}}
        />
      </template>
    );

    // Wait for the async theme list before opening the picker.
    await settled();

    const themes = selectKit(THEME_PICKER);
    await themes.expand();

    assert.strictEqual(
      themes.rows().length,
      2,
      "theme components are not offered"
    );
    await themes.selectRowByValue(9);
    await themes.selectRowByValue(5);
    await themes.collapse();

    // The default multi-select header joins the selected names.
    assert
      .dom(`${THEME_PICKER} .formatted-selection`)
      .hasText("Horizon, Awesome");

    await click(".dbc-admin-banner-form__actions .btn-primary");

    assert.deepEqual(submitted.theme_ids, [9, 5]);
  });

  test("keeps saved theme ids selected and disables the picker while saving", async function (assert) {
    this.noop = () => {};

    await render(
      <template>
        <BannerForm
          @banner={{hash
            title="Initial title"
            page_scope="all"
            theme_ids=(array 5 9)
            enabled=true
            blank_image=true
            position=0
          }}
          @saving={{true}}
          @onSave={{this.noop}}
          @onCancel={{this.noop}}
        />
      </template>
    );

    // Wait for the async theme list so the saved ids resolve to their names.
    await settled();

    assert.dom(THEME_PICKER).hasClass("is-disabled");
    assert
      .dom(`${THEME_PICKER} .formatted-selection`)
      .hasText("Awesome, Horizon");
  });

  test("disables mutating actions while saving", async function (assert) {
    this.noop = () => {};

    await render(
      <template>
        <BannerForm
          @banner={{hash
            title="Initial title"
            page_scope="all"
            enabled=true
            blank_image=true
            position=0
          }}
          @saving={{true}}
          @onSave={{this.noop}}
          @onCancel={{this.noop}}
        />
      </template>
    );

    assert.dom(".dbc-admin-banner-form .btn-primary").isDisabled();
    assert.dom(".dbc-admin-banner-form__actions .btn-default").isDisabled();
    assert.dom("#dbc-banner-desktop-uploader__input").hasAttribute("disabled");
    assert.dom("#dbc-banner-title").isDisabled();
    assert.dom("#dbc-banner-page-scope").isDisabled();
    assert.dom("#dbc-banner-starts-at").isDisabled();
    assert.dom(".d-toggle-switch__checkbox").exists({ count: 2 });
    assert
      .dom(
        ".dbc-admin-banner-form__toggles .d-toggle-switch:first-child button"
      )
      .isDisabled();
    assert
      .dom(".dbc-admin-banner-form__toggles .d-toggle-switch:last-child button")
      .isDisabled();
  });

  test("removing an upload restores the configured URL fallback", async function (assert) {
    let submitted;
    this.save = (values) => (submitted = values);
    this.cancel = () => {};

    await render(
      <template>
        <BannerForm
          @banner={{hash
            title="Uploaded banner"
            image_url="https://cdn.example.test/fallback.png"
            upload_id=42
            upload_url="/uploads/default/original/banner.png"
            page_scope="all"
            enabled=true
            blank_image=false
            position=0
          }}
          @saving={{false}}
          @onSave={{this.save}}
          @onCancel={{this.cancel}}
        />
      </template>
    );

    assert.dom("#dbc-banner-desktop-uploader").hasClass("has-image");

    await click("#dbc-banner-desktop-uploader .btn-danger");

    assert.dom("#dbc-banner-desktop-uploader").hasClass("no-image");
    await click(".dbc-admin-banner-form__actions .btn-primary");

    assert.strictEqual(submitted.upload_id, null);
    assert.strictEqual(submitted.upload_url, null);
    assert.strictEqual(
      submitted.image_url,
      "https://cdn.example.test/fallback.png"
    );
  });
});
