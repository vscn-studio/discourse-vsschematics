import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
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
  @service siteSettings;
  @tracked files = [];
  @tracked busy = false;
  @tracked error;

  @action select(event) {
    this.error = null;
    this.files = [];
    const files = Array.from(event.target.files);
    if (!files.length) {
      return;
    }
    if (files.some((file) => file.webkitRelativePath?.split("/").length > 2)) {
      this.error = i18n("vsschematics.select_one_folder");
      return;
    }
    const size = files.reduce((total, file) => total + file.size, 0);
    if (size > this.siteSettings.vsschematics_max_package_mb * 1024 * 1024) {
      this.error = i18n("vsschematics.upload_limit", {
        mb: this.siteSettings.vsschematics_max_package_mb,
      });
      return;
    }
    this.files = files;
  }

  get folder() {
    const first = this.files[0];
    return (
      first?.webkitRelativePath?.split("/")[0] ||
      this.files.find((file) => /\.vsbp$/i.test(file.name))?.name
    );
  }

  get disabled() {
    return this.busy || !this.files.length;
  }

  @action async submit(event) {
    event.preventDefault();
    if (this.disabled) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const data = new FormData();
      this.files.forEach((file) => data.append("files[]", file, file.name));
      const { id } = await ajax("/schematics/publish.json", {
        type: "POST",
        data,
        processData: false,
        contentType: false,
      });
      this.args.closeModal();
      await this.router.transitionTo("schematic", id);
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal @title={{i18n "vsschematics.publish"}} @closeModal={{@closeModal}}>
      <:body>
        <form id="vss-upload" class="vss-upload" {{on "submit" this.submit}}>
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
          <small>{{i18n
              "vsschematics.upload_limit"
              mb=this.siteSettings.vsschematics_max_package_mb
            }}</small>
          {{#if this.files.length}}
            <div class="vss-selection" role="status"><strong
              >{{this.folder}}</strong>
              <span>{{i18n
                  "vsschematics.file_count"
                  count=this.files.length
                }}</span>
            </div>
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
          @icon="upload"
          @label="vsschematics.publish"
          @disabled={{this.disabled}}
          @isLoading={{this.busy}}
        />
      </:footer>
    </DModal>
  </template>
}
