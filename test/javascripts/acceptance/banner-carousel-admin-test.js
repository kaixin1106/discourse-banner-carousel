import {
  click,
  currentURL,
  fillIn,
  select,
  settled,
  visit,
  waitFor,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import selectKit from "discourse/tests/helpers/select-kit-helper";
import { i18n } from "discourse-i18n";

const ADMIN_ROOT = "/admin/plugins/discourse-banner-carousel";
const THEME_PICKER = ".dbc-admin-banner-form__themes";

function makeBanner(overrides = {}) {
  return {
    id: 1,
    title: "Homepage launch",
    subtitle: "First announcement",
    image_url: "/uploads/default/homepage.png",
    mobile_image_url: null,
    target_url: "/latest",
    alt_text: "Homepage launch",
    page_scope: "home",
    theme_ids: [],
    blank_image: false,
    enabled: true,
    position: 0,
    starts_at: null,
    ends_at: null,
    upload_id: null,
    mobile_upload_id: null,
    upload_url: null,
    mobile_upload_url: null,
    created_at: "2026-08-20T00:00:00.000Z",
    updated_at: "2026-08-20T00:00:00.000Z",
    ...overrides,
  };
}

acceptance("Admin - Banner carousel", function (needs) {
  let banners;
  let createRequest;
  let updateRequest;
  let toggleRequest;
  let reorderRequest;
  let deletedId;

  needs.user({ admin: true });

  needs.hooks.beforeEach(() => {
    banners = [
      makeBanner(),
      makeBanner({
        id: 2,
        title: "Topic tips",
        subtitle: "Second announcement",
        image_url: "/uploads/default/topic.png",
        page_scope: "topic",
        position: 1,
      }),
    ];
    createRequest = null;
    updateRequest = null;
    toggleRequest = null;
    reorderRequest = null;
    deletedId = null;
  });

  needs.pretender((server, helper) => {
    server.get("/banner-carousel/banners.json", () =>
      helper.response({
        banners: banners.map((banner) => ({ ...banner })),
      })
    );

    server.get("/admin/plugins/discourse-banner-carousel.json", () =>
      helper.response({
        id: "discourse-banner-carousel",
        name: "discourse-banner-carousel",
        enabled: true,
        has_settings: false,
        humanized_name: "Banner carousel",
        is_discourse_owned: false,
        admin_route: {
          label: "discourse_banner_carousel.title",
          location: "discourse-banner-carousel",
          use_new_show_route: true,
        },
      })
    );

    server.get(`${ADMIN_ROOT}/banners.json`, () =>
      helper.response({ banners: banners.map((banner) => ({ ...banner })) })
    );

    server.get("/admin/themes.json", () =>
      helper.response({
        themes: [
          { id: 5, name: "Awesome", component: false },
          { id: 9, name: "Horizon", component: false },
          { id: 12, name: "Header links", component: true },
        ],
        extras: { color_schemes: [], locale: "en" },
      })
    );

    server.get(`${ADMIN_ROOT}/banners/:id`, (request) => {
      const banner = banners.find(
        (item) => item.id === Number.parseInt(request.params.id, 10)
      );
      return helper.response({ banner: { ...banner } });
    });

    server.post(`${ADMIN_ROOT}/banners.json`, (request) => {
      createRequest = helper.parsePostData(request.requestBody);
      const created = makeBanner({
        ...createRequest,
        // parsePostData keeps array params under their bracketed form; the
        // real API casts and returns integers.
        theme_ids: (createRequest["theme_ids[]"] || []).map(Number),
        id: 3,
        enabled: createRequest.enabled !== "false",
        blank_image: createRequest.blank_image === "true",
        position: Number(createRequest.position || 0),
      });
      banners.push(created);
      return helper.response({ banner: { ...created } });
    });

    server.put(`${ADMIN_ROOT}/banners/reorder.json`, (request) => {
      reorderRequest = helper
        .parsePostData(request.requestBody)
        ["ids[]"].map(Number);
      banners = reorderRequest.map((id, position) => ({
        ...banners.find((banner) => banner.id === id),
        position,
      }));
      return helper.response({
        banners: banners.map((banner) => ({ ...banner })),
      });
    });

    server.put(`${ADMIN_ROOT}/banners/:id`, (request) => {
      const id = Number.parseInt(request.params.id, 10);
      const data = helper.parsePostData(request.requestBody);
      const existing = banners.find((banner) => banner.id === id);

      if (Object.keys(data).length === 1 && "enabled" in data) {
        toggleRequest = { id, enabled: data.enabled };
      } else {
        updateRequest = { ...data, id };
      }

      const updated = {
        ...existing,
        ...data,
        enabled:
          data.enabled === undefined
            ? existing.enabled
            : data.enabled === "true",
        blank_image:
          data.blank_image === undefined
            ? existing.blank_image
            : data.blank_image === "true",
        position:
          data.position === undefined
            ? existing.position
            : Number(data.position),
      };
      banners = banners.map((banner) => (banner.id === id ? updated : banner));
      return helper.response({ banner: { ...updated } });
    });

    server.delete(`${ADMIN_ROOT}/banners/:id`, (request) => {
      deletedId = Number.parseInt(request.params.id, 10);
      banners = banners.filter((banner) => banner.id !== deletedId);
      return helper.response({ success: true });
    });
  });

  test("renders the configured banner list", async function (assert) {
    await visit(`${ADMIN_ROOT}/banners`);

    assert.strictEqual(currentURL(), `${ADMIN_ROOT}/banners`);
    assert.dom(".d-page-subheader__title").hasText("Banner carousel");
    assert
      .dom(".dbc-admin-banners__table tbody .d-table__row")
      .exists({ count: 2 });
    assert
      .dom(
        ".dbc-admin-banners__table tbody .d-table__row:first-child .d-table__overview-name"
      )
      .hasText("Homepage launch");
    assert
      .dom(
        ".dbc-admin-banners__table tbody .d-table__row:nth-child(2) .d-table__overview-name"
      )
      .hasText("Topic tips");
    assert
      .dom(".d-page-subheader__actions .btn-primary")
      .hasText(i18n("discourse_banner_carousel.admin.add"));
  });

  test("creates a banner and edits it on the destination route", async function (assert) {
    await visit(`${ADMIN_ROOT}/banners`);
    await click(".d-page-subheader__actions .btn-primary");

    assert.strictEqual(currentURL(), `${ADMIN_ROOT}/banners/new`);
    assert.dom(".dbc-admin-banner-form").exists();

    await fillIn("#dbc-banner-title", "Release notes");
    await fillIn("#dbc-banner-image-url", "/uploads/default/release-notes.png");
    await fillIn("#dbc-banner-target-url", "/t/release-notes/42");
    await select("#dbc-banner-page-scope", "topic");
    // The theme options load asynchronously; make sure the picker is mounted
    // before driving it so interactions never race the initial render.
    await waitFor(`${THEME_PICKER} .select-kit-header`, { timeout: 2000 });
    await settled();
    const themes = selectKit(THEME_PICKER);
    await themes.expand();
    assert.strictEqual(
      themes.rows().length,
      2,
      "theme components are not offered"
    );
    await themes.selectRowByValue(9);
    await settled();
    await themes.collapse();
    await fillIn("#dbc-banner-starts-at", "2026-08-21T09:30");
    await fillIn("#dbc-banner-ends-at", "2026-08-22T18:45");
    await fillIn("#dbc-banner-position", "2");
    await click(".dbc-admin-banner-form__actions .btn-primary");

    assert.strictEqual(createRequest.title, "Release notes");
    assert.strictEqual(
      createRequest.image_url,
      "/uploads/default/release-notes.png"
    );
    assert.strictEqual(createRequest.target_url, "/t/release-notes/42");
    assert.strictEqual(createRequest.page_scope, "topic");
    // parsePostData keeps array params under their bracketed form.
    assert.deepEqual(createRequest["theme_ids[]"], ["9"]);
    assert.strictEqual(
      createRequest.starts_at,
      new Date("2026-08-21T09:30").toISOString()
    );
    assert.strictEqual(
      createRequest.ends_at,
      new Date("2026-08-22T18:45").toISOString()
    );
    assert.strictEqual(createRequest.position, "2");
    assert.strictEqual(currentURL(), `${ADMIN_ROOT}/banners/3/edit`);
    assert.dom("#dbc-banner-title").hasValue("Release notes");
    assert.dom("#dbc-banner-page-scope").hasValue("topic");
    assert.dom(`${THEME_PICKER} .formatted-selection`).hasText("Horizon");
    assert.dom("#dbc-banner-starts-at").hasValue("2026-08-21T09:30");
    assert.dom("#dbc-banner-ends-at").hasValue("2026-08-22T18:45");

    await fillIn("#dbc-banner-title", "Updated release notes");
    await fillIn("#dbc-banner-position", "4");
    await click(".dbc-admin-banner-form__actions .btn-primary");

    assert.strictEqual(updateRequest.id, 3);
    assert.strictEqual(updateRequest.title, "Updated release notes");
    assert.strictEqual(updateRequest.position, "4");
    assert.dom("#dbc-banner-title").hasValue("Updated release notes");
  });

  test("toggles, reorders, and deletes banners", async function (assert) {
    await visit(`${ADMIN_ROOT}/banners`);

    await click(
      ".dbc-admin-banners__table tbody .d-table__row:first-child .d-toggle-switch__checkbox"
    );

    assert.deepEqual(toggleRequest, { id: 1, enabled: "false" });
    assert
      .dom(
        ".dbc-admin-banners__table tbody .d-table__row:first-child .d-toggle-switch__checkbox"
      )
      .hasAttribute("aria-checked", "false");

    await click(
      ".dbc-admin-banners__table tbody .d-table__row:first-child td:nth-child(4) button:last-of-type"
    );

    assert.deepEqual(reorderRequest, [2, 1]);
    assert
      .dom(
        ".dbc-admin-banners__table tbody .d-table__row:first-child .d-table__overview-name"
      )
      .hasText("Topic tips");

    await click(
      ".dbc-admin-banners__table tbody .d-table__row:first-child .btn-danger"
    );

    assert
      .dom(".dialog-body")
      .hasText(i18n("discourse_banner_carousel.admin.delete_confirm"));
    assert.strictEqual(deletedId, null, "deletion waits for confirmation");

    await click(".dialog-footer .btn-primary");

    assert.strictEqual(deletedId, 2);
    assert
      .dom(".dbc-admin-banners__table tbody .d-table__row")
      .exists({ count: 1 });
    assert
      .dom(
        ".dbc-admin-banners__table tbody .d-table__row:first-child .d-table__overview-name"
      )
      .hasText("Homepage launch");
  });
});
