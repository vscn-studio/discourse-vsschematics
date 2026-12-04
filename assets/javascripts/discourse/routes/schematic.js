import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";

export default class SchematicRoute extends DiscourseRoute {
  model({ blueprint_id }) {
    return ajax("/schematics/" + blueprint_id + "/details.json");
  }

  titleToken() {
    return this.currentModel?.manifest.name;
  }
}
