import { click, fillIn, visit, waitFor } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { i18n } from "discourse-i18n";

acceptance("AI blueprint background generation", function (needs) {
  const prompt = "Build a museum";
  let requestId;
  let submissions;

  needs.user();
  needs.settings({ vsschematics_enabled: true });
  needs.pretender((server, helper) => {
    submissions = 0;
    server.get("/schematics/ai/workspace.json", () =>
      helper.response({
        versions: ["1.22.7"],
        community_model: "Community model",
        limit: 3,
        remaining: submissions ? 2 : 3,
        generation: submissions
          ? {
              status: "pending",
              phase: "running",
              request_id: requestId,
              prompt,
              version: "1.22.7",
            }
          : null,
      })
    );
    server.post("/schematics/ai/generate.json", (request) => {
      submissions++;
      requestId = helper.parsePostData(request.requestBody).request_id;
      return helper.response(202, {
        status: "pending",
        phase: "queued",
        request_id: requestId,
        remaining: 2,
      });
    });
    server.get("/schematics/catalog.json", () =>
      helper.response({ items: [], page: 1, pages: 1 })
    );
    server.get("/schematics/ai/requests/:uuid", (request) =>
      request.params.uuid === `${requestId}.json`
        ? helper.response({
            status: "failed",
            error: "Model service timed out",
            remaining: 3,
          })
        : helper.response(404, {})
    );
  });

  test("reopening a pending generation fetches its result without submitting it again", async function (assert) {
    await visit("/schematics/ai");
    const form = ".vss-ai-chat form";
    await fillIn(`${form} textarea`, prompt);
    await click(`${form} button[type=submit]`);
    assert.dom(`${form} [role=status]`).hasText(i18n("vsschematics.ai.queued"));

    await visit("/schematics");
    await visit("/schematics/ai");
    assert
      .dom(`${form} [role=status]`)
      .hasText(i18n("vsschematics.ai.running"));
    assert.dom(`${form} textarea`).isDisabled();
    assert.dom(`${form} textarea`).hasValue(prompt);
    await waitFor(`${form} [role=alert]`, { timeout: 8000 });
    assert.dom(`${form} [role=alert]`).hasText("Model service timed out");
    assert.dom(`${form} button[type=submit]`).isEnabled();
    assert.dom(`${form} textarea`).hasValue(prompt);
    assert.strictEqual(submissions, 1);
  });
});
