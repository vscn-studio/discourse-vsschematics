import Component from "@glimmer/component";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DSegmentedControl from "discourse/components/d-segmented-control";
import { i18n } from "discourse-i18n";

export default class SchematicTabs extends Component {
  @service currentUser;
  @service router;

  get pages() {
    const pages = [{ value: "all", label: i18n("vsschematics.all") }];
    if (this.currentUser) {
      pages.push({
        value: "favorites",
        label: i18n("vsschematics.my_favorites"),
      });
    }
    pages.push({ value: "ai", label: i18n("vsschematics.ai.title") });
    return pages;
  }

  @action
  selectPage(page) {
    if (page === "ai") {
      return this.router.transitionTo("schematic-ai");
    }
    return this.router.transitionTo("schematics", {
      queryParams: { favorites: page === "favorites", page: 1 },
    });
  }

  <template>
    <DSegmentedControl
      @name="vsschematics-page"
      @label="vsschematics.title"
      @items={{this.pages}}
      @value={{@value}}
      @onSelect={{this.selectPage}}
    />
  </template>
}
