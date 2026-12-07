import { apiInitializer } from "discourse/lib/api";
import { i18n } from "discourse-i18n";

export default apiInitializer((api) => {
  if (api.container.lookup("service:site-settings").vsschematics_enabled) {
    if (api.getCurrentUser()?.admin) {
      api.addAdminPluginConfigurationNav("discourse-vsschematics", [
        {
          label: "vsschematics.credit_codes.title",
          route: "adminPlugins.show.vsschematics-credit-codes",
        },
      ]);
    }
    api.addCommunitySectionLink({
      name: "vsschematics",
      route: "schematics",
      icon: "cubes",
      title: i18n("vsschematics.title"),
      text: i18n("vsschematics.title"),
    });
  }
});
