import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export default class SchematicAiRoute extends DiscourseRoute {
  model() {
    return ajax("/schematics/ai/workspace.json");
  }

  titleToken() {
    return i18n("vsschematics.ai.title");
  }
}
