import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

const url = "/admin/plugins/discourse-vsschematics/credit-codes.json";

function localTime(timestamp) {
  return new Date(timestamp).toLocaleString();
}

class CreditCodes extends Component {
  @tracked codes = "";
  @tracked points = "1";
  @tracked available = this.args.data.available;
  @tracked redemptions = this.args.data.redemptions;
  @tracked hasMore = this.args.data.has_more;
  @tracked saving = false;
  @tracked loading = false;
  @tracked result;
  @tracked saveError;
  @tracked historyError;

  get cannotSave() {
    return this.saving || !this.codes.trim();
  }

  @action edit(field, event) {
    this[field] = event.target.value;
    this.saveError = null;
    this.result = null;
  }

  @action async save(event) {
    event.preventDefault();
    if (this.cannotSave) {
      return;
    }
    this.saving = true;
    this.result = null;
    this.saveError = null;
    try {
      const result = await ajax(url, {
        type: "POST",
        data: { redemption_codes: this.codes, points: this.points },
        ignoreUnsent: false,
      });
      this.available = result.available;
      this.result = result;
      this.codes = "";
    } catch (e) {
      this.saveError = extractError(e);
    } finally {
      this.saving = false;
    }
  }

  @action async loadMore() {
    if (this.loading || !this.hasMore) {
      return;
    }
    this.loading = true;
    this.historyError = null;
    const last = this.redemptions.at(-1);
    try {
      const next = await ajax(url, {
        data: { before_time: last.redeemed_at, before_id: last.id },
        ignoreUnsent: false,
      });
      this.redemptions = [...this.redemptions, ...next.redemptions];
      this.hasMore = next.has_more;
    } catch (e) {
      this.historyError = extractError(e);
    } finally {
      this.loading = false;
    }
  }

  <template>
    <section class="vss-credit-codes">
      <h2>{{i18n "vsschematics.credit_codes.title"}}</h2>
      <form {{on "submit" this.save}}>
        <label>{{i18n "vsschematics.credit_codes.batch"}}
          <textarea
            rows="5"
            required
            disabled={{this.saving}}
            spellcheck="false"
            value={{this.codes}}
            {{on "input" (fn this.edit "codes")}}
          ></textarea>
        </label>
        <label>{{i18n "vsschematics.credit_codes.points_each"}}
          <input
            type="number"
            min="1"
            max="2147483647"
            step="1"
            required
            disabled={{this.saving}}
            value={{this.points}}
            {{on "input" (fn this.edit "points")}}
          />
        </label>
        <DButton
          class="btn-primary"
          @type="submit"
          @label="vsschematics.credit_codes.add"
          @disabled={{this.cannotSave}}
        />
        {{#if this.result}}<p role="status">{{i18n
              "vsschematics.credit_codes.added"
              added=this.result.added
              skipped=this.result.skipped
            }}</p>{{/if}}
        {{#if this.saveError}}<p
            class="vss-error"
            role="alert"
          >{{this.saveError}}</p>{{/if}}
      </form>
      <p>{{i18n
          "vsschematics.credit_codes.available"
          number=this.available
        }}</p>
      <h3>{{i18n "vsschematics.credit_codes.history"}}</h3>
      {{#if this.redemptions.length}}
        <div class="vss-credit-history"><table>
            <thead><tr>
                <th scope="col">{{i18n "vsschematics.ai.redemption_code"}}</th>
                <th scope="col">{{i18n "vsschematics.credit_codes.member"}}</th>
                <th scope="col">{{i18n "vsschematics.credit_codes.points"}}</th>
                <th scope="col">{{i18n
                    "vsschematics.credit_codes.used_at"
                  }}</th>
              </tr></thead>
            <tbody>{{#each this.redemptions key="id" as |entry|}}
                <tr><td><code>{{entry.code}}</code></td>
                  <td>{{if
                      entry.user_id
                      entry.username
                      (i18n
                        "vsschematics.credit_codes.deleted_user"
                        username=entry.username
                      )
                    }}</td>
                  <td>{{entry.points}}</td>
                  <td><time datetime={{entry.redeemed_at}}>{{localTime
                        entry.redeemed_at
                      }}</time></td>
                </tr>
              {{/each}}</tbody>
          </table></div>
        {{#if this.hasMore}}
          <DButton
            @action={{this.loadMore}}
            @disabled={{this.loading}}
            @label="vsschematics.credit_codes.more"
          />
        {{/if}}
        {{#if this.historyError}}<p
            class="vss-error"
            role="alert"
          >{{this.historyError}}</p>{{/if}}
      {{else}}
        <p>{{i18n "vsschematics.credit_codes.empty"}}</p>
      {{/if}}
    </section>
  </template>
}

export default <template><CreditCodes @data={{@controller.model}} /></template>
