import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export default class SchematicsRoute extends DiscourseRoute {
  queryParams = {
    q: { refreshModel: true },
    favorites: { refreshModel: true },
    page: { refreshModel: true },
  };

  async model(filters) {
    return {
      ...(await ajax("/schematics/catalog.json", { data: filters })),
      filters,
    };
  }

  titleToken() {
    return i18n("vsschematics.title");
  }
}
