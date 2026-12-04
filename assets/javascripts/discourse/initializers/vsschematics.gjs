import { apiInitializer } from "discourse/lib/api";
import { i18n } from "discourse-i18n";

export default apiInitializer((api) => {
  if (api.container.lookup("service:site-settings").vsschematics_enabled) {
    api.addCommunitySectionLink({
      name: "vsschematics",
      route: "schematics",
      icon: "cubes",
      title: i18n("vsschematics.title"),
      text: i18n("vsschematics.title"),
    });
  }
});
