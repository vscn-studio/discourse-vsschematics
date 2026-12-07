export default {
  resource: "admin.adminPlugins.show",
  path: "/plugins",
  map() {
    this.route("vsschematics-credit-codes", { path: "credit-codes" });
  },
};
