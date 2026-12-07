import { click, fillIn, select, visit, waitFor } from "@ember/test-helpers";
import { test } from "qunit";
import sinon from "sinon";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { i18n } from "discourse-i18n";

acceptance("AI blueprint background generation", function (needs) {
  const prompt = "Build a museum";
  let requestId;
  let submissions;
  let detail;
  let completed;
  let previews;

  needs.user();
  needs.settings({ vsschematics_enabled: true });
  needs.pretender((server, helper) => {
    submissions = 0;
    previews = 0;
    completed = false;
    server.get("/schematics/ai/workspace.json", () =>
      helper.response({
        versions: ["1.22.7"],
        community_model: "Community model",
        default_detail: "simple",
        limit: 3,
        remaining: submissions ? 2 : 3,
        generation: submissions
          ? {
              status: "pending",
              phase: "running",
              request_id: requestId,
              prompt,
              version: "1.22.7",
              detail_level: detail,
            }
          : null,
      })
    );
    server.post("/schematics/ai/generate.json", (request) => {
      submissions++;
      const data = helper.parsePostData(request.requestBody);
      requestId = data.request_id;
      detail = data.detail_level;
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
    server.get("/schematics/ai/requests/:uuid", (request) => {
      if (request.params.uuid !== `${requestId}.json`) {
        return helper.response(404, {});
      }
      if (completed) {
        return helper.response({
          status: "completed",
          remaining: 2,
          draft: {
            id: 42,
            name: "Museum",
            conversation: [],
            version: "1.22.7",
            detail_level: detail,
          },
        });
      }
      return helper.response({
        status: "failed",
        error: "Model service timed out",
        remaining: 3,
      });
    });
    server.get("/schematics/ai/42/preview.json", () => {
      previews++;
      if (previews === 1) {
        return helper.response(503, {});
      }
      return helper.response({
        dimensions: { x: 1, y: 1, z: 1 },
        indices: [0],
        blockIds: [1],
        palette: { 1: { code: "game:rock-granite", material: "Stone" } },
        chisels: [],
        decorIndices: [],
        decorIds: [],
      });
    });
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

  test("detail reaches the job and a saved draft can retry its preview independently", async function (assert) {
    await visit("/schematics/ai");
    const detailSelect = ".vss-ai-controls label:last-child select";
    assert.dom(detailSelect).hasValue("simple");
    await select(detailSelect, "detailed");
    await fillIn(".vss-ai-chat textarea", prompt);
    completed = true;
    await click(".vss-ai-chat button[type=submit]");
    assert.strictEqual(detail, "detailed");
    await waitFor(".vss-ai-preview [role=alert] button", { timeout: 8000 });
    assert
      .dom(".vss-ai-preview [download]")
      .hasAttribute("href", "/schematics/ai/42/download");
    await click(".vss-ai-preview [role=alert] button");
    assert.dom(".vss-ai-preview canvas").exists();
    assert.dom(".vss-ai-preview h2").hasText("Museum");
    assert.strictEqual(previews, 2);
    assert.strictEqual(submissions, 1);
  });

  test("an accepted submission keeps polling without randomUUID or writable preferences", async function (assert) {
    await visit("/schematics/ai");
    const sandbox = sinon.createSandbox();
    try {
      if (crypto.randomUUID) {
        sandbox.stub(crypto, "randomUUID").value(undefined);
      }
      const save = sandbox
        .stub(this.owner.lookup("service:key-value-store"), "setObject")
        .throws(new DOMException("Storage is full", "QuotaExceededError"));
      await fillIn(".vss-ai-chat textarea", prompt);
      await click(".vss-ai-chat button[type=submit]");
      assert.true(save.calledOnce);
      assert.true(
        /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(
          requestId
        )
      );
      await waitFor(".vss-ai-chat [role=alert]", { timeout: 8000 });
      assert
        .dom(".vss-ai-chat [role=alert]")
        .hasText("Model service timed out");
      assert.strictEqual(submissions, 1);
    } finally {
      sandbox.restore();
    }
  });
});
