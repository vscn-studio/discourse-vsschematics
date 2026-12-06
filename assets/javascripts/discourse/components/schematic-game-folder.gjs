import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { modifier } from "ember-modifier";
import getURL from "discourse/lib/get-url";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import {
  assetsFromFiles,
  assetsFromHandle,
  savedDirectory,
} from "../lib/local-game-assets";

export default class SchematicGameFolder extends Component {
  @tracked remembered;
  @tracked fallback = !window.showDirectoryPicker;
  @tracked error;
  selection = 0;

  get key() {
    return getURL("/schematics/ai") + "/" + this.args.userId;
  }

  restore = modifier(() => {
    const selection = this.selection;
    if (!this.fallback) {
      (async () => {
        const handle = await savedDirectory(this.key);
        if (handle && selection === this.selection) {
          this.remembered = handle;
          if (
            (await handle.queryPermission({ mode: "read" })) === "granted" &&
            selection === this.selection
          ) {
            await this.useHandle(handle, selection);
          }
        }
      })().catch(() => {});
    }
    return () => this.selection++;
  });

  async useHandle(handle, selection) {
    const assets = await assetsFromHandle(handle);
    if (selection === this.selection) {
      this.remembered = handle;
      this.error = null;
      this.args.onChange(assets);
      await savedDirectory(this.key, handle).catch(() => {});
    }
  }

  @action async pick() {
    const selection = ++this.selection;
    try {
      const handle = await window.showDirectoryPicker({
        id: "vsschematics",
        mode: "read",
      });
      await this.useHandle(handle, selection);
    } catch (e) {
      if (e.name === "SecurityError") {
        this.fallback = true;
      } else if (e.name !== "AbortError") {
        this.error = i18n("vsschematics.ai.invalid_folder");
      }
    }
  }

  @action async reconnect() {
    const selection = ++this.selection;
    try {
      if (
        (await this.remembered.requestPermission({ mode: "read" })) ===
        "granted"
      ) {
        await this.useHandle(this.remembered, selection);
      }
    } catch {
      this.error = i18n("vsschematics.ai.invalid_folder");
    }
  }

  @action selectFiles(event) {
    if (event.target.files.length) {
      try {
        this.args.onChange(assetsFromFiles(event.target.files));
        this.error = null;
      } catch {
        this.error = i18n("vsschematics.ai.invalid_folder");
      }
    }
    event.target.value = "";
  }

  get mismatched() {
    return (
      this.args.assets?.version &&
      this.args.assets.version !== this.args.version
    );
  }

  <template>
    <div class="vss-game-folder" {{this.restore}}>
      {{#if this.fallback}}
        <label>{{i18n "vsschematics.ai.folder"}}
          <input
            type="file"
            webkitdirectory
            multiple
            {{on "change" this.selectFiles}}
          />
        </label>
      {{else}}
        <DButton @label="vsschematics.ai.folder" @action={{this.pick}} />
        {{#unless @assets}}
          {{#if this.remembered}}
            <DButton
              @label="vsschematics.ai.reconnect"
              @action={{this.reconnect}}
            />
          {{/if}}
        {{/unless}}
      {{/if}}
      {{#if @assets}}
        <span>{{@assets.name}} {{@assets.version}}</span>
      {{/if}}
      <p class="vss-muted">{{i18n "vsschematics.ai.folder_hint"}}</p>
      {{#if this.mismatched}}
        <p role="status">{{i18n
            "vsschematics.ai.folder_version"
            version=@version
          }}</p>
      {{/if}}
      {{#if this.error}}<p
          class="vss-error"
          role="alert"
        >{{this.error}}</p>{{/if}}
    </div>
  </template>
}
