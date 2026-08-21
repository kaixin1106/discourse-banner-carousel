import AdminConfigAreaCard from "discourse/admin/components/admin-config-area-card";
import BackButton from "discourse/components/back-button";
import BannerForm from "discourse/plugins/discourse-banner-carousel/discourse/components/banner-form";

export default <template>
  <div class="dbc-admin-banner-edit admin-detail">
    <BackButton
      @route="adminPlugins.show.discourse-banner-carousel-banners"
      @label="discourse_banner_carousel.admin.title"
    />
    <AdminConfigAreaCard @heading="discourse_banner_carousel.admin.edit">
      <:content>
        <BannerForm
          @banner={{@controller.model}}
          @saving={{@controller.saving}}
          @onSave={{@controller.save}}
          @onCancel={{@controller.cancel}}
        />
      </:content>
    </AdminConfigAreaCard>
  </div>
</template>
