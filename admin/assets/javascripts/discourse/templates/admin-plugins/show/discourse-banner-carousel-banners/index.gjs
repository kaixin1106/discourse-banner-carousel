import { concat, fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { LinkTo } from "@ember/routing";
import AdminConfigAreaEmptyList from "discourse/admin/components/admin-config-area-empty-list";
import DButton from "discourse/ui-kit/d-button";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DToggleSwitch from "discourse/ui-kit/d-toggle-switch";
import { i18n } from "discourse-i18n";

export default <template>
  <div class="dbc-admin-banners admin-detail">
    <DPageSubheader
      @titleLabel={{i18n "discourse_banner_carousel.admin.title"}}
      @descriptionLabel={{i18n "discourse_banner_carousel.admin.description"}}
    >
      <:actions as |actions|>
        <actions.Primary
          @label="discourse_banner_carousel.admin.add"
          @route="adminPlugins.show.discourse-banner-carousel-banners.new"
          @icon="plus"
        />
      </:actions>
    </DPageSubheader>

    {{#if @controller.banners.length}}
      <table class="d-table dbc-admin-banners__table">
        <thead class="d-table__header">
          <tr>
            <th>{{i18n "discourse_banner_carousel.admin.title_label"}}</th>
            <th>{{i18n "discourse_banner_carousel.admin.page_scope"}}</th>
            <th>{{i18n "discourse_banner_carousel.admin.enabled"}}</th>
            <th>{{i18n "discourse_banner_carousel.admin.position"}}</th>
            <th></th>
          </tr>
        </thead>
        <tbody class="d-table__body">
          {{#each @controller.banners as |banner|}}
            <tr class="d-table__row">
              <td class="d-table__cell --overview">
                <LinkTo
                  class="d-table__overview-link"
                  @route="adminPlugins.show.discourse-banner-carousel-banners.edit"
                  @model={{banner.id}}
                >
                  <span class="d-table__overview-name">
                    {{if
                      banner.title
                      banner.title
                      (i18n
                        "discourse_banner_carousel.admin.image_only_banner"
                      )
                    }}
                  </span>
                  {{#if banner.subtitle}}
                    <span
                      class="dbc-admin-banners__subtitle"
                    >{{banner.subtitle}}</span>
                  {{/if}}
                </LinkTo>
              </td>
              <td class="d-table__cell --detail">
                <div class="d-table__mobile-label">
                  {{i18n "discourse_banner_carousel.admin.page_scope"}}
                </div>
                {{i18n
                  (concat
                    "discourse_banner_carousel.admin.scope_" banner.page_scope
                  )
                }}
              </td>
              <td class="d-table__cell --detail">
                <div class="d-table__mobile-label">
                  {{i18n "discourse_banner_carousel.admin.enabled"}}
                </div>
                <DToggleSwitch
                  @state={{banner.enabled}}
                  disabled={{@controller.pending}}
                  {{on "click" (fn @controller.toggle banner)}}
                  @label="discourse_banner_carousel.admin.enabled"
                />
              </td>
              <td class="d-table__cell --detail">
                <div class="d-table__mobile-label">
                  {{i18n "discourse_banner_carousel.admin.position"}}
                </div>
                <span>{{banner.position}}</span>
                <DButton
                  @icon="arrow-up"
                  @title="discourse_banner_carousel.admin.move_up"
                  @ariaLabel="discourse_banner_carousel.admin.move_up"
                  @disabled={{@controller.pending}}
                  @action={{fn @controller.move banner -1}}
                  class="btn-transparent btn-small"
                />
                <DButton
                  @icon="arrow-down"
                  @title="discourse_banner_carousel.admin.move_down"
                  @ariaLabel="discourse_banner_carousel.admin.move_down"
                  @disabled={{@controller.pending}}
                  @action={{fn @controller.move banner 1}}
                  class="btn-transparent btn-small"
                />
              </td>
              <td class="d-table__cell --controls">
                <div class="d-table__cell-actions">
                  <LinkTo
                    class="btn btn-default btn-small"
                    @route="adminPlugins.show.discourse-banner-carousel-banners.edit"
                    @model={{banner.id}}
                  >{{i18n "discourse_banner_carousel.admin.edit"}}</LinkTo>
                  <DButton
                    @label="discourse_banner_carousel.admin.delete"
                    @action={{fn @controller.destroy banner}}
                    @disabled={{@controller.pending}}
                    class="btn-danger btn-small"
                  />
                </div>
              </td>
            </tr>
          {{/each}}
        </tbody>
      </table>
    {{else}}
      <AdminConfigAreaEmptyList
        @emptyLabel="discourse_banner_carousel.admin.empty"
        @ctaLabel="discourse_banner_carousel.admin.add"
        @ctaRoute="adminPlugins.show.discourse-banner-carousel-banners.new"
      />
    {{/if}}
  </div>
</template>
