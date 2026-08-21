export default {
  resource: "admin.adminPlugins.show",
  path: "/plugins",

  map() {
    this.route(
      "discourse-banner-carousel-banners",
      { path: "banners" },
      function () {
        this.route("new");
        this.route("edit", { path: "/:id/edit" });
      }
    );
  },
};
