import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import UppyImageUploader from "discourse/components/uppy-image-uploader";
import DButton from "discourse/ui-kit/d-button";
import DSelect from "discourse/ui-kit/d-select";
import DTextField from "discourse/ui-kit/d-text-field";
import DTextarea from "discourse/ui-kit/d-textarea";
import DToggleSwitch from "discourse/ui-kit/d-toggle-switch";
import MultiSelect from "discourse/select-kit/components/multi-select";
import { i18n } from "discourse-i18n";

const SCOPE_OPTIONS = [
  { value: "all", label: "discourse_banner_carousel.admin.scope_all" },
  { value: "home", label: "discourse_banner_carousel.admin.scope_home" },
  {
    value: "discovery",
    label: "discourse_banner_carousel.admin.scope_discovery",
  },
  {
    value: "category",
    label: "discourse_banner_carousel.admin.scope_category",
  },
  { value: "topic", label: "discourse_banner_carousel.admin.scope_topic" },
];

function toDatetimeLocal(value) {
  if (!value) {
    return "";
  }

  const date = new Date(value);
  if (Number.isNaN(date.getTime())) {
    return "";
  }

  const offset = date.getTimezoneOffset() * 60_000;
  return new Date(date.getTime() - offset).toISOString().slice(0, 16);
}

export default class BannerForm extends Component {
  @tracked values = {};
  // Selectable interface themes, loaded once per form. Components are not
  // offered because visitors never browse "under" a component; the resolved
  // interface theme is always a top-level theme.
  @tracked themeOptions = [];

  constructor(owner, args) {
    super(owner, args);
    this.values = {
      ...(args.banner || {}),
      starts_at: toDatetimeLocal(args.banner?.starts_at),
      ends_at: toDatetimeLocal(args.banner?.ends_at),
    };
    this.loadThemeOptions();
  }

  async loadThemeOptions() {
    let themes;
    try {
      const response = await ajax("/admin/themes.json");
      themes = Array.isArray(response?.themes) ? response.themes : [];
    } catch {
      // Fail open with an empty picker: the banner keeps its saved theme_ids
      // and every other field stays editable.
      themes = [];
    }
    // Never write tracked state on a component that went away meanwhile.
    if (this.isDestroying || this.isDestroyed) {
      return;
    }
    this.themeOptions = themes
      .filter((theme) => !theme.component)
      .map((theme) => ({ id: Number(theme.id), name: theme.name }))
      .sort((a, b) => a.name.localeCompare(b.name));
  }

  @action
  setValue(field, value) {
    this.values = { ...this.values, [field]: value };
  }

  @action
  setThemeIds(values) {
    // select-kit hands back the selected values; keep them as a clean list
    // of unique integers so the payload matches the API contract.
    const ids = [...new Set((values || []).map(Number))].filter((id) =>
      Number.isFinite(id)
    );
    this.setValue("theme_ids", ids);
  }

  @action
  setTextarea(field, event) {
    this.setValue(field, event.target.value);
  }

  @action
  toggle(field) {
    this.setValue(field, !this.values[field]);
  }

  @action
  uploadDone(idField, urlField, upload) {
    this.values = {
      ...this.values,
      [idField]: upload.id,
      [urlField]: upload.url,
    };
  }

  @action
  uploadDeleted(idField, urlField) {
    this.values = {
      ...this.values,
      [idField]: null,
      [urlField]: null,
    };
  }

  @action
  submit(event) {
    event.preventDefault();
    this.args.onSave(this.values);
  }

  <template>
    <form class="dbc-admin-banner-form" {{on "submit" this.submit}}>
      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-title">{{i18n
            "discourse_banner_carousel.admin.title_label"
          }}</label>
        <DTextField
          id="dbc-banner-title"
          @value={{this.values.title}}
          @onChangeImmediate={{fn this.setValue "title"}}
          disabled={{@saving}}
          maxlength="200"
        />
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-subtitle">{{i18n
            "discourse_banner_carousel.admin.subtitle_label"
          }}</label>
        <DTextarea
          id="dbc-banner-subtitle"
          @value={{this.values.subtitle}}
          @input={{fn this.setTextarea "subtitle"}}
          disabled={{@saving}}
          rows="3"
        />
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-image-url">{{i18n
            "discourse_banner_carousel.admin.image_url"
          }}</label>
        <DTextField
          id="dbc-banner-image-url"
          @value={{this.values.image_url}}
          @onChangeImmediate={{fn this.setValue "image_url"}}
          disabled={{@saving}}
          type="text"
          inputmode="url"
        />
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-mobile-image-url">{{i18n
            "discourse_banner_carousel.admin.mobile_image_url"
          }}</label>
        <DTextField
          id="dbc-banner-mobile-image-url"
          @value={{this.values.mobile_image_url}}
          @onChangeImmediate={{fn this.setValue "mobile_image_url"}}
          disabled={{@saving}}
          type="text"
          inputmode="url"
        />
      </div>

      <div class="dbc-admin-banner-form__upload-fields">
        <div class="dbc-admin-banner-form__field">
          <span>{{i18n "discourse_banner_carousel.admin.desktop_upload"}}</span>
          <UppyImageUploader
            @id="dbc-banner-desktop-uploader"
            @type="banner_carousel"
            @imageUrl={{this.values.upload_url}}
            @disabled={{@saving}}
            @onUploadDone={{fn this.uploadDone "upload_id" "upload_url"}}
            @onUploadDeleted={{fn this.uploadDeleted "upload_id" "upload_url"}}
            @previewSize="cover"
          />
        </div>
        <div class="dbc-admin-banner-form__field">
          <span>{{i18n "discourse_banner_carousel.admin.mobile_upload"}}</span>
          <UppyImageUploader
            @id="dbc-banner-mobile-uploader"
            @type="banner_carousel"
            @imageUrl={{this.values.mobile_upload_url}}
            @disabled={{@saving}}
            @onUploadDone={{fn
              this.uploadDone
              "mobile_upload_id"
              "mobile_upload_url"
            }}
            @onUploadDeleted={{fn
              this.uploadDeleted
              "mobile_upload_id"
              "mobile_upload_url"
            }}
            @previewSize="cover"
          />
        </div>
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-target-url">{{i18n
            "discourse_banner_carousel.admin.target_url"
          }}</label>
        <DTextField
          id="dbc-banner-target-url"
          @value={{this.values.target_url}}
          @onChangeImmediate={{fn this.setValue "target_url"}}
          disabled={{@saving}}
          type="text"
          inputmode="url"
        />
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-alt-text">{{i18n
            "discourse_banner_carousel.admin.alt_text"
          }}</label>
        <DTextField
          id="dbc-banner-alt-text"
          @value={{this.values.alt_text}}
          @onChangeImmediate={{fn this.setValue "alt_text"}}
          disabled={{@saving}}
          maxlength="500"
        />
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-page-scope">{{i18n
            "discourse_banner_carousel.admin.page_scope"
          }}</label>
        <DSelect
          id="dbc-banner-page-scope"
          @value={{this.values.page_scope}}
          @onChange={{fn this.setValue "page_scope"}}
          @includeNone={{false}}
          disabled={{@saving}}
          as |select|
        >
          {{#each SCOPE_OPTIONS as |option|}}
            <select.Option @value={{option.value}}>
              {{i18n option.label}}
            </select.Option>
          {{/each}}
        </DSelect>
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-theme-ids">{{i18n
            "discourse_banner_carousel.admin.theme_ids"
          }}</label>
        <MultiSelect
          @id="dbc-banner-theme-ids"
          class="dbc-admin-banner-form__themes"
          @value={{this.values.theme_ids}}
          @content={{this.themeOptions}}
          @onChange={{this.setThemeIds}}
          @options={{hash
            allowAny=false
            castInteger=true
            disabled=@saving
            none="discourse_banner_carousel.admin.theme_ids_none"
          }}
        />
        <p class="dbc-admin-banner-form__hint">
          {{i18n "discourse_banner_carousel.admin.theme_ids_hint"}}
        </p>
      </div>

      <div class="dbc-admin-banner-form__toggles">
        <DToggleSwitch
          @state={{this.values.enabled}}
          @label="discourse_banner_carousel.admin.enabled"
          disabled={{@saving}}
          {{on "click" (fn this.toggle "enabled")}}
        />
        <DToggleSwitch
          @state={{this.values.blank_image}}
          @label="discourse_banner_carousel.admin.blank_image"
          disabled={{@saving}}
          {{on "click" (fn this.toggle "blank_image")}}
        />
      </div>

      <div class="dbc-admin-banner-form__schedule">
        <div class="dbc-admin-banner-form__field">
          <label for="dbc-banner-starts-at">{{i18n
              "discourse_banner_carousel.admin.starts_at"
            }}</label>
          <input
            id="dbc-banner-starts-at"
            type="datetime-local"
            value={{this.values.starts_at}}
            disabled={{@saving}}
            {{on "input" (fn this.setTextarea "starts_at")}}
          />
        </div>
        <div class="dbc-admin-banner-form__field">
          <label for="dbc-banner-ends-at">{{i18n
              "discourse_banner_carousel.admin.ends_at"
            }}</label>
          <input
            id="dbc-banner-ends-at"
            type="datetime-local"
            value={{this.values.ends_at}}
            disabled={{@saving}}
            {{on "input" (fn this.setTextarea "ends_at")}}
          />
        </div>
      </div>

      <div class="dbc-admin-banner-form__field">
        <label for="dbc-banner-position">{{i18n
            "discourse_banner_carousel.admin.position"
          }}</label>
        <input
          id="dbc-banner-position"
          type="number"
          min="0"
          value={{this.values.position}}
          disabled={{@saving}}
          {{on "input" (fn this.setTextarea "position")}}
        />
      </div>

      <p class="dbc-admin-banner-form__hint">
        {{i18n "discourse_banner_carousel.admin.upload_hint"}}
      </p>

      <div class="dbc-admin-banner-form__actions">
        <DButton
          @type="submit"
          @label="discourse_banner_carousel.admin.save"
          @disabled={{@saving}}
          class="btn-primary"
        />
        <DButton
          @action={{@onCancel}}
          @label="cancel"
          @disabled={{@saving}}
          class="btn-default"
        />
      </div>
    </form>
  </template>
}
