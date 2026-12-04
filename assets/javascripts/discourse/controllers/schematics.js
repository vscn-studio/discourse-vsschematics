import { tracked } from "@glimmer/tracking";
import Controller from "@ember/controller";

export default class SchematicsController extends Controller {
  queryParams = ["q", "favorites", "page"];
  @tracked q = "";
  @tracked favorites = false;
  @tracked page = 1;
}
