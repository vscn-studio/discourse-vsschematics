import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";

export default class SchematicFavorite extends Component {
  @service currentUser;
  @tracked result;
  @tracked busy = false;

  get state() {
    return this.result?.source === this.args.blueprint
      ? this.result
      : this.args.blueprint;
  }

  get label() {
    return i18n(
      this.state.favorited ? "vsschematics.unfavorite" : "vsschematics.favorite"
    );
  }

  @action async toggle() {
    if (this.busy) {
      return;
    }
    const source = this.args.blueprint;
    this.busy = true;
    try {
      const state = await ajax("/schematics/" + source.id + "/favorite.json", {
        type: this.state.favorited ? "DELETE" : "PUT",
      });
      this.result = { ...state, source };
      await this.args.onChange?.();
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    {{#if this.currentUser}}
      <button
        type="button"
        class="vss-favorite {{if this.state.favorited 'is-saved'}}"
        title={{this.label}}
        aria-label={{this.label}}
        aria-pressed={{if this.state.favorited "true" "false"}}
        disabled={{this.busy}}
        {{on "click" this.toggle}}
      >
        {{dIcon (if this.state.favorited "bookmark" "far-bookmark")}}
        {{this.state.favorite_count}}
      </button>
    {{else}}
      <span
        class="vss-favorite"
        aria-label={{i18n "vsschematics.favorites"}}
        title={{i18n "vsschematics.favorites"}}
      >
        {{dIcon "far-bookmark"}}
        {{this.state.favorite_count}}
      </span>
    {{/if}}
  </template>
}
