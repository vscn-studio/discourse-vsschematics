import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { Input, Textarea } from "@ember/component";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";

export default class SchematicUpload extends Component {
  @service router;
  @tracked files = [];
  @tracked busy = false;
  @tracked error;
  @tracked name = this.blueprint?.manifest.name;
  @tracked author = this.blueprint?.manifest.author;
  @tracked description = this.blueprint?.manifest.description;

  get blueprint() {
    return this.args.model?.blueprint;
  }

  @action async select(event) {
    const files = Array.from(event.target.files);
    this.error = null;
    this.name = undefined;
    this.files = files;
    if (!files.length) {
      return;
    }
    if (files.some((file) => file.webkitRelativePath?.split("/").length > 2)) {
      this.error = i18n("vsschematics.select_one_folder");
      return;
    }
    const manifest = files.find((file) => file.name === "preview.json");
    if (!manifest || manifest.size > 512 * 1024) {
      this.error = i18n("vsschematics.read_manifest_failed");
      return;
    }
    try {
      const details = JSON.parse(await manifest.text());
      if (this.files !== files) {
        return;
      }
      if (
        !["name", "author", "description"].every(
          (key) => typeof details?.[key] === "string"
        )
      ) {
        this.error = i18n("vsschematics.read_manifest_failed");
        return;
      }
      this.name = details.name;
      this.author = details.author;
      this.description = details.description;
    } catch {
      if (this.files === files) {
        this.error = i18n("vsschematics.read_manifest_failed");
      }
    }
  }

  get folder() {
    const first = this.files[0];
    return (
      first?.webkitRelativePath?.split("/")[0] ||
      this.files.find((file) => /\.vsbp$/i.test(file.name))?.name
    );
  }

  get hasDetails() {
    return this.name !== undefined;
  }

  get disabled() {
    return this.busy || !this.name?.trim();
  }

  @action async submit(event) {
    event.preventDefault();
    if (this.disabled) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const details = {
        name: this.name,
        author: this.author,
        description: this.description,
      };
      if (this.blueprint) {
        await ajax("/schematics/" + this.blueprint.id + ".json", {
          type: "PATCH",
          data: { details },
        });
        this.args.closeModal();
        await this.router.refresh("schematic");
      } else {
        const data = new FormData();
        this.files.forEach((file) => data.append("files[]", file, file.name));
        for (const [key, value] of Object.entries(details)) {
          data.append(`details[${key}]`, value);
        }
        const { id } = await ajax("/schematics/publish.json", {
          type: "POST",
          data,
          processData: false,
          contentType: false,
        });
        this.args.closeModal();
        await this.router.transitionTo("schematic", id);
      }
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal
      @title={{if
        this.blueprint
        (i18n "vsschematics.edit")
        (i18n "vsschematics.publish")
      }}
      @closeModal={{@closeModal}}
    >
      <:body>
        <form id="vss-upload" class="vss-upload" {{on "submit" this.submit}}>
          {{#unless this.blueprint}}
            <p>{{i18n "vsschematics.export_hint"}}</p>
            <code>VintagestoryData/Buildwright/Exports/</code>
            <label>{{i18n "vsschematics.folder"}}
              <input
                type="file"
                webkitdirectory
                multiple
                disabled={{this.busy}}
                {{on "change" this.select}}
              />
            </label>
            <details>
              <summary>{{i18n "vsschematics.choose_files"}}</summary>
              <input
                type="file"
                multiple
                accept=".vsbp,.json,.mesh,.png"
                disabled={{this.busy}}
                aria-label={{i18n "vsschematics.choose_files"}}
                {{on "change" this.select}}
              />
            </details>
            {{#if this.files.length}}
              <div class="vss-selection" role="status"><strong
                >{{this.folder}}</strong>
                <span>{{i18n
                    "vsschematics.file_count"
                    count=this.files.length
                  }}</span>
              </div>
            {{/if}}
          {{/unless}}
          {{#if this.hasDetails}}
            <label>{{i18n "vsschematics.name"}}
              <Input @value={{this.name}} required disabled={{this.busy}} />
            </label>
            <label>{{i18n "vsschematics.author"}}
              <Input @value={{this.author}} disabled={{this.busy}} />
            </label>
            <label>{{i18n "vsschematics.description"}}
              <Textarea
                @value={{this.description}}
                rows="5"
                disabled={{this.busy}}
              />
            </label>
          {{/if}}
          {{#if this.error}}<p
              class="vss-error"
              role="alert"
            >{{this.error}}</p>{{/if}}
        </form>
      </:body>
      <:footer>
        <DButton
          class="btn-primary"
          @form="vss-upload"
          @type="submit"
          @icon={{if this.blueprint "check" "upload"}}
          @label={{if
            this.blueprint
            "vsschematics.save"
            "vsschematics.publish"
          }}
          @disabled={{this.disabled}}
          @isLoading={{this.busy}}
        />
      </:footer>
    </DModal>
  </template>
}
