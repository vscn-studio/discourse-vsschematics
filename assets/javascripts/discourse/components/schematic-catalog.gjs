import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import getURL from "discourse/lib/get-url";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import SchematicUpload from "./modal/schematic-upload";
import SchematicFavorite from "./schematic-favorite";
import SchematicPreview from "./schematic-preview";

export default class SchematicCatalog extends Component {
  @service currentUser;
  @service modal;
  @service router;
  @tracked searchDraft;

  get searchText() {
    const query = this.args.data.filters.q;
    return this.searchDraft?.query === query ? this.searchDraft.text : query;
  }

  @action
  editSearch(event) {
    this.searchDraft = { query: this.args.data.filters.q, text: event.target.value };
  }

  get loginUrl() {
    return getURL("/login");
  }
  get paginated() {
    return this.args.data.pages > 1;
  }
  get first() {
    return this.args.data.page <= 1;
  }
  get last() {
    return this.args.data.page >= this.args.data.pages;
  }

  @action publish() {
    this.modal.show(SchematicUpload);
  }

  @action search(event) {
    event.preventDefault();
    const q = new FormData(event.currentTarget).get("q").trim();
    this.router.transitionTo("schematics", { queryParams: { q, page: 1 } });
  }

  @action filter(favorites) {
    this.router.transitionTo("schematics", {
      queryParams: { favorites, page: 1 },
    });
  }

  @action paginate(step) {
    this.router.transitionTo("schematics", {
      queryParams: { page: this.args.data.page + step },
    });
  }

  @action afterFavorite() {
    if (this.args.data.filters.favorites) {
      return this.router.refresh("schematics");
    }
  }

  <template>
    <section class="vss-page">
      <header class="vss-heading">
        <h1>{{i18n "vsschematics.title"}}</h1>
        {{#if this.currentUser}}
          <DButton
            class="btn-primary"
            @icon="upload"
            @label="vsschematics.publish"
            @action={{this.publish}}
          />
        {{else}}
          <a class="btn btn-primary" href={{this.loginUrl}}>{{dIcon "upload"}}
            {{i18n "vsschematics.login_publish"}}</a>
        {{/if}}
      </header>
      <div class="vss-toolbar">
        <div class="vss-tabs">
          <button
            type="button"
            class={{unless @data.filters.favorites "active"}}
            aria-pressed={{if @data.filters.favorites "false" "true"}}
            {{on "click" (fn this.filter false)}}
          >
            {{i18n "vsschematics.all"}}
          </button>
          {{#if this.currentUser}}
            <button
              type="button"
              class={{if @data.filters.favorites "active"}}
              aria-pressed={{if @data.filters.favorites "true" "false"}}
              {{on "click" (fn this.filter true)}}
            >
              {{dIcon "far-bookmark"}}
              {{i18n "vsschematics.my_favorites"}}
            </button>
          {{/if}}
        </div>
        <form role="search" class="vss-search" {{on "submit" this.search}}>
          <input
            type="search"
            name="q"
            value={{this.searchText}}
            {{on "input" this.editSearch}}
            maxlength="200"
            placeholder={{i18n "vsschematics.search_hint"}}
            aria-label={{i18n "vsschematics.search_hint"}}
          />
          <DButton
            @type="submit"
            @icon="magnifying-glass"
            @title="vsschematics.search"
          />
        </form>
      </div>
      {{#if @data.items.length}}
        <div class="vss-grid">
          {{#each @data.items key="id" as |item|}}
            <article class="vss-card">
              <LinkTo
                @route="schematic"
                @model={{item.id}}
                class="vss-card-link"
              >
                <SchematicPreview @blueprint={{item}} />
                <div class="vss-card-title"><h2>{{item.manifest.name}}</h2>
                  <span>{{item.manifest.author}}</span>
                </div>
              </LinkTo>
              <div class="vss-card-meta">
                <span title={{i18n "vsschematics.dimensions"}}>{{dIcon "cube"}}
                  {{item.manifest.dimensions.x}}
                  ×
                  {{item.manifest.dimensions.y}}
                  ×
                  {{item.manifest.dimensions.z}}
                </span>
                <SchematicFavorite
                  @blueprint={{item}}
                  @onChange={{this.afterFavorite}}
                />
              </div>
            </article>
          {{/each}}
        </div>
      {{else}}
        <div class="vss-empty">{{dIcon "cubes"}}
          {{#if @data.filters.q}}<p>{{i18n "vsschematics.no_matches"}}</p>
          {{else if @data.filters.favorites}}<p>{{i18n
                "vsschematics.no_favorites"
              }}</p>
          {{else}}<p>{{i18n "vsschematics.empty"}}</p>{{/if}}
        </div>
      {{/if}}
      {{#if this.paginated}}
        <nav class="vss-pagination" aria-label={{i18n "vsschematics.pages"}}>
          <DButton
            @icon="chevron-left"
            @title="vsschematics.previous"
            @disabled={{this.first}}
            @action={{fn this.paginate -1}}
          />
          <span>{{@data.page}} / {{@data.pages}}</span>
          <DButton
            @icon="chevron-right"
            @title="vsschematics.next"
            @disabled={{this.last}}
            @action={{fn this.paginate 1}}
          />
        </nav>
      {{/if}}
    </section>
  </template>
}
