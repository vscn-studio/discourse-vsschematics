import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import { clipboardCopy, escapeExpression } from "discourse/lib/utilities";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import SchematicUpload from "./modal/schematic-upload";
import SchematicFavorite from "./schematic-favorite";
import SchematicPreview from "./schematic-preview";

export default class SchematicDetail extends Component {
  @service dialog;
  @service modal;
  @service router;
  @tracked copiedId;
  @tracked manualLink;

  get downloadUrl() {
    return getURL("/schematics/" + this.args.blueprint.id + "/download");
  }
  get shareLabel() {
    return this.copiedId === this.args.blueprint.id
      ? "vsschematics.copied"
      : "vsschematics.copy_link";
  }
  get shareUrl() {
    return new URL(
      getURL("/schematics/" + this.args.blueprint.id),
      window.location.origin
    ).href;
  }

  @action async copyLink() {
    try {
      await clipboardCopy(this.shareUrl);
      this.copiedId = this.args.blueprint.id;
    } catch {
      this.manualLink = this.shareUrl;
    }
  }

  @action edit() {
    this.modal.show(SchematicUpload, {
      model: { blueprint: this.args.blueprint },
    });
  }

  @action remove() {
    const blueprint = this.args.blueprint;
    this.dialog.deleteConfirm({
      message: i18n("vsschematics.confirm_delete", {
        name: escapeExpression(blueprint.manifest.name),
      }),
      didConfirm: async () => {
        try {
          await ajax("/schematics/" + blueprint.id + ".json", {
            type: "DELETE",
          });
          await this.router.transitionTo("schematics");
        } catch (error) {
          popupAjaxError(error);
        }
      },
    });
  }

  <template>
    <article class="vss-page vss-detail">
      <LinkTo @route="schematics" class="vss-back">{{dIcon "chevron-left"}}
        {{i18n "vsschematics.title"}}</LinkTo>
      <header class="vss-heading"><h1>{{@blueprint.manifest.name}}</h1>
        <div class="vss-actions">
          <SchematicFavorite @blueprint={{@blueprint}} />
          {{#if @blueprint.can_edit}}
            <DButton
              @icon="pencil"
              @label="vsschematics.edit"
              @action={{this.edit}}
            />
          {{/if}}
          <DButton
            @icon="link"
            @title={{this.shareLabel}}
            @label={{this.shareLabel}}
            @action={{this.copyLink}}
          />
          <a class="btn btn-primary" href={{this.downloadUrl}} download>{{dIcon
              "download"
            }}
            {{i18n "vsschematics.download"}}</a>
        </div>
      </header>
      {{#if this.manualLink}}<input
          class="vss-share-url"
          type="text"
          readonly
          value={{this.shareUrl}}
          aria-label={{i18n "vsschematics.copy_link"}}
        />{{/if}}
      <SchematicPreview @blueprint={{@blueprint}} @interactive={{true}} />
      <dl class="vss-facts">
        <div><dt>{{i18n "vsschematics.author"}}</dt><dd
          >{{@blueprint.manifest.author}}</dd></div>
        {{#if @blueprint.uploader}}<div><dt>{{i18n
                "vsschematics.uploader"
              }}</dt><dd>{{@blueprint.uploader}}</dd></div>{{/if}}
        <div><dt>{{i18n "vsschematics.dimensions"}}</dt><dd
          >{{@blueprint.manifest.dimensions.x}}
            ×
            {{@blueprint.manifest.dimensions.y}}
            ×
            {{@blueprint.manifest.dimensions.z}}</dd></div>
        <div><dt>{{i18n "vsschematics.blocks"}}</dt><dd
          >{{@blueprint.manifest.blockCount}}</dd></div>
        <div><dt>{{i18n "vsschematics.materials"}}</dt><dd
          >{{@blueprint.manifest.materialCount}}</dd></div>
        <div><dt>{{i18n "vsschematics.game_version"}}</dt><dd
          >{{@blueprint.manifest.gameVersion}}</dd></div>
      </dl>
      {{#if @blueprint.manifest.description}}
        <section><h2>{{i18n "vsschematics.description"}}</h2><p
            class="vss-description"
          >{{@blueprint.manifest.description}}</p></section>
      {{/if}}
      <section><h2>{{i18n "vsschematics.dependencies"}}</h2>
        {{#if @blueprint.manifest.requiredMods.length}}
          <ul class="vss-mods">
            {{#each @blueprint.manifest.requiredMods as |mod|}}
              <li><strong>{{mod.name}}</strong>
                <code>{{mod.id}}</code>
                <span>{{mod.version}}</span></li>
            {{/each}}
          </ul>
        {{else}}<p>{{i18n "vsschematics.no_dependencies"}}</p>{{/if}}
        <a
          href="https://mods.vintagestory.at/buildwright"
          target="_blank"
          rel="noopener noreferrer"
        >{{i18n "vsschematics.buildwright"}}</a>
      </section>
      {{#if @blueprint.can_delete}}
        <footer>
          <DButton
            class="btn-danger"
            @icon="trash"
            @label="vsschematics.remove"
            @action={{this.remove}}
          />
        </footer>
      {{/if}}
    </article>
  </template>
}
