import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { modifier } from "ember-modifier";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import SchematicGameFolder from "./schematic-game-folder";
import SchematicPreview from "./schematic-preview";
import SchematicTabs from "./schematic-tabs";

export default class SchematicAi extends Component {
  @service currentUser;
  @service keyValueStore;
  @tracked draft = this.args.data.draft;
  @tracked version =
    this.args.data.generation?.version ||
    this.draft?.version ||
    this.args.data.versions[0];
  @tracked remaining = this.args.data.remaining;
  @tracked limit = this.args.data.limit;
  @tracked prompt = "";
  @tracked apiKey = "";
  @tracked assets;
  @tracked switchingVersion = false;
  @tracked generating = false;
  @tracked phase;
  @tracked error;
  requestId;
  pollTimer;

  constructor() {
    super(...arguments);
    this.restoreGeneration(this.args.data.generation);
  }

  willDestroy() {
    clearTimeout(this.pollTimer);
    super.willDestroy(...arguments);
  }

  get busy() {
    return this.switchingVersion || this.generating;
  }

  get progressLabel() {
    return `vsschematics.ai.${this.phase || "background"}`;
  }

  get settingsKey() {
    return getURL("/schematics/ai") + "/" + this.currentUser?.id;
  }
  preferences = this.keyValueStore.getObject(this.settingsKey) || {};
  @tracked mode =
    this.args.data.community_model && this.preferences.mode !== "custom"
      ? "community"
      : "custom";
  @tracked endpoint = this.preferences.endpoint || "";
  @tracked model = this.preferences.model || "";

  get loginUrl() {
    return getURL("/login");
  }
  get downloadUrl() {
    return getURL(`/schematics/ai/${this.draft.id}/download`);
  }
  get disabled() {
    return (
      this.busy ||
      (!this.remaining && !this.requestId) ||
      !this.prompt.trim() ||
      (this.mode === "custom" && (!this.endpoint.trim() || !this.model.trim()))
    );
  }

  // Keep the composer usable across the daily reset, including a suspended browser tab.
  dailyReset = modifier(() => {
    let timer;
    let active = true;
    const refresh = async () => {
      try {
        const quota = await ajax("/schematics/ai/quota.json");
        if (active && !this.busy) {
          this.remaining = quota.remaining;
          this.limit = quota.limit;
        }
      } catch {
        // The generation response also updates the authoritative allowance.
      }
    };
    const schedule = () => {
      const now = new Date();
      clearTimeout(timer);
      const midnight = new Date(now);
      midnight.setUTCHours(24, 0, 0, 0);
      timer = setTimeout(
        () => {
          refresh();
          schedule();
        },
        midnight - now + 100
      );
    };
    const visible = () => {
      if (!document.hidden) {
        refresh();
        schedule();
      }
    };
    schedule();
    document.addEventListener("visibilitychange", visible);
    return () => {
      active = false;
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", visible);
    };
  });

  @action change(field, event) {
    this[field] = event.target.value;
    this.requestId = null;
    this.error = null;
  }

  @action setAssets(assets) {
    this.assets = assets;
  }

  @action newDesign() {
    this.draft = null;
    this.prompt = "";
    this.error = null;
    this.requestId = null;
  }

  @action async changeVersion(event) {
    const version = event.target.value;
    this.switchingVersion = true;
    try {
      const result = await ajax("/schematics/ai/workspace.json", {
        data: { version },
      });
      if (this.isDestroying) {
        return;
      }
      this.version = version;
      this.draft = result.draft;
      this.remaining = result.remaining;
      this.limit = result.limit;
      this.restoreGeneration(result.generation);
    } catch (e) {
      event.target.value = this.version;
      this.error = extractError(e);
    } finally {
      this.switchingVersion = false;
    }
  }

  restoreGeneration(generation) {
    this.prompt = generation?.prompt || "";
    this.error = generation?.error
      ? i18n("vsschematics.ai.last_error", { error: generation.error })
      : null;
    this.generating = generation?.status === "pending";
    this.phase = generation?.phase;
    this.requestId = this.generating ? generation.request_id : null;
    if (this.generating) {
      this.schedulePoll();
    }
  }

  schedulePoll(delay = 3000) {
    clearTimeout(this.pollTimer);
    this.pollTimer = setTimeout(() => this.poll(), delay);
  }

  async poll() {
    const url = `/schematics/ai/requests/${this.requestId}.json`;
    try {
      const result = await ajax(url, { ignoreUnsent: false });
      if (!this.isDestroying) {
        this.applyGeneration(result);
      }
    } catch (e) {
      if (!this.isDestroying) {
        this.handleRequestError(e, true);
      }
    }
  }

  applyGeneration(result) {
    this.remaining = result.remaining;
    this.error = result.error;
    this.phase = result.phase;
    if (result.status === "pending") {
      this.schedulePoll();
      return;
    }
    this.generating = false;
    this.requestId = null;
    if (result.draft) {
      this.draft = result.draft;
      this.prompt = "";
    }
  }

  handleRequestError(error, polling) {
    const xhr = error.jqXHR || error;
    if (Number.isInteger(xhr.responseJSON?.remaining)) {
      this.remaining = xhr.responseJSON.remaining;
    } else if (
      xhr.status === 0 ||
      xhr.status >= 500 ||
      (polling && xhr.status === 429)
    ) {
      // The POST may already have reached the server. Only repeat the status GET.
      this.error = i18n("vsschematics.ai.reconnecting");
      this.schedulePoll(10000);
      return;
    }
    this.generating = false;
    if (polling && xhr.status === 404) {
      this.error = i18n("vsschematics.ai.request_missing");
      // Reusing the same UUID makes a manual retry safe even after a lost response.
      return;
    }
    this.requestId = null;
    this.error = extractError(error);
  }

  @action async generate(event) {
    event.preventDefault();
    if (this.disabled) {
      return;
    }
    this.generating = true;
    this.phase = null;
    this.error = null;
    try {
      this.requestId ||= crypto.randomUUID();
      const data = {
        mode: this.mode,
        prompt: this.prompt,
        version: this.version,
        request_id: this.requestId,
        parent_id: this.draft?.id,
      };
      if (this.mode === "custom") {
        data.custom = {
          endpoint: this.endpoint,
          model: this.model,
          api_key: this.apiKey,
        };
      }
      const result = await ajax("/schematics/ai/generate.json", {
        type: "POST",
        data,
        ignoreUnsent: false,
      });
      if (this.isDestroying) {
        return;
      }
      this.keyValueStore.setObject({
        key: this.settingsKey,
        value: { mode: this.mode, endpoint: this.endpoint, model: this.model },
      });
      this.applyGeneration(result);
    } catch (e) {
      if (!this.isDestroying) {
        this.handleRequestError(e, false);
      }
    }
  }

  <template>
    <section class="vss-page vss-ai">
      <header class="vss-heading"><h1>{{i18n "vsschematics.ai.title"}}</h1>
        {{#if this.currentUser}}
          <span class="vss-ai-quota" {{this.dailyReset}}>{{i18n
              "vsschematics.ai.quota"
              remaining=this.remaining
              limit=this.limit
            }}</span>
        {{/if}}
      </header>
      <div class="vss-toolbar"><SchematicTabs @value="ai" /></div>
      {{#if this.currentUser}}
        <div class="vss-ai-layout">
          <section class="vss-ai-chat">
            <div class="vss-ai-controls">
              <label>{{i18n "vsschematics.game_version"}}
                <select
                  disabled={{this.busy}}
                  {{on "change" this.changeVersion}}
                >
                  {{#each @data.versions as |v|}}<option
                      value={{v}}
                      selected={{eq v this.version}}
                    >{{v}}</option>{{/each}}
                </select>
              </label>
              <label>{{i18n "vsschematics.ai.provider"}}
                <select
                  disabled={{this.busy}}
                  {{on "change" (fn this.change "mode")}}
                >
                  {{#if @data.community_model}}
                    <option
                      value="community"
                      selected={{eq this.mode "community"}}
                    >{{i18n
                        "vsschematics.ai.community"
                        model=@data.community_model
                      }}</option>
                  {{/if}}
                  <option
                    value="custom"
                    selected={{eq this.mode "custom"}}
                  >{{i18n "vsschematics.ai.custom"}}</option>
                </select>
              </label>
            </div>
            {{#if (eq this.mode "custom")}}
              <fieldset class="vss-ai-provider" disabled={{this.busy}}>
                <legend>{{i18n "vsschematics.ai.custom"}}</legend>
                <label>{{i18n "vsschematics.ai.endpoint"}}
                  <input
                    type="url"
                    value={{this.endpoint}}
                    placeholder="https://…/v1"
                    maxlength="2048"
                    {{on "input" (fn this.change "endpoint")}}
                  />
                </label>
                <label>{{i18n "vsschematics.ai.model"}}
                  <input
                    type="text"
                    value={{this.model}}
                    maxlength="200"
                    {{on "input" (fn this.change "model")}}
                  />
                </label>
                <label>{{i18n "vsschematics.ai.key"}}
                  <input
                    type="password"
                    value={{this.apiKey}}
                    autocomplete="off"
                    maxlength="4096"
                    {{on "input" (fn this.change "apiKey")}}
                  />
                </label>
              </fieldset>
            {{/if}}
            {{#if this.draft}}
              <ol
                class="vss-conversation"
                aria-label={{i18n "vsschematics.ai.conversation"}}
              >
                {{#each this.draft.conversation as |turn|}}
                  <li><p><strong
                      >{{this.currentUser.username}}</strong>{{turn.prompt}}</p>
                    <p><strong>{{i18n
                          "vsschematics.ai.title"
                        }}</strong>{{turn.reply}}</p></li>
                {{/each}}
              </ol>
            {{/if}}
            <form {{on "submit" this.generate}}>
              <label>{{i18n "vsschematics.ai.prompt"}}
                <textarea
                  rows="4"
                  maxlength="2000"
                  required
                  disabled={{this.busy}}
                  value={{this.prompt}}
                  placeholder={{i18n "vsschematics.ai.prompt_hint"}}
                  {{on "input" (fn this.change "prompt")}}
                ></textarea>
              </label>
              <div class="vss-actions">
                <DButton
                  class="btn-primary"
                  @type="submit"
                  @disabled={{this.disabled}}
                  @label={{if
                    this.generating
                    "vsschematics.ai.generating"
                    (if
                      this.draft
                      "vsschematics.ai.revise"
                      "vsschematics.ai.generate"
                    )
                  }}
                />
                {{#if this.draft}}
                  <DButton
                    @action={{this.newDesign}}
                    @disabled={{this.busy}}
                    @label="vsschematics.ai.new_design"
                  />
                {{/if}}
              </div>
              {{#if this.generating}}<p class="vss-muted" role="status">{{i18n
                    this.progressLabel
                  }}</p>{{/if}}
              {{#if this.error}}<p
                  class="vss-error"
                  role="alert"
                >{{this.error}}</p>{{/if}}
            </form>
          </section>
          <section class="vss-ai-preview">
            <h2>{{if
                this.draft
                this.draft.name
                (i18n "vsschematics.ai.preview")
              }}</h2>
            {{#if this.draft}}
              <SchematicPreview
                @interactive={{true}}
                @draft={{this.draft}}
                @assets={{this.assets}}
              />
              <div class="vss-ai-result">
                <span>{{this.draft.preview.dimensions.x}}
                  ×
                  {{this.draft.preview.dimensions.y}}
                  ×
                  {{this.draft.preview.dimensions.z}}
                  ·
                  {{i18n
                    "vsschematics.ai.block_count"
                    count=this.draft.preview.indices.length
                  }}</span>
                <a
                  class="btn btn-primary"
                  href={{this.downloadUrl}}
                  download
                >{{dIcon "download"}} {{i18n "vsschematics.download"}}</a>
              </div>
            {{else}}
              <div class="vss-preview vss-ai-empty"><span
                  class="vss-preview-status"
                >{{dIcon "cubes"}} {{i18n "vsschematics.ai.empty"}}</span></div>
            {{/if}}
            <SchematicGameFolder
              @userId={{this.currentUser.id}}
              @assets={{this.assets}}
              @version={{this.version}}
              @onChange={{this.setAssets}}
            />
          </section>
        </div>
      {{else}}
        <p>{{i18n "vsschematics.ai.guest" limit=@data.limit}}</p>
        <a class="btn btn-primary" href={{this.loginUrl}}>{{i18n "log_in"}}</a>
      {{/if}}
    </section>
  </template>
}
