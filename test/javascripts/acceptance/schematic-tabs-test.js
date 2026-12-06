import { click, currentURL, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const group = ".vss-toolbar .d-segmented-control";
const option = (page) => `${group} input[value="${page}"]`;

function setupGallery(needs) {
  needs.settings({ vsschematics_enabled: true });
  needs.pretender((server, helper) => {
    server.get("/schematics/catalog.json", (request) =>
      helper.response({
        items: [],
        page: Number(request.queryParams.page || 1),
        pages: 3,
      })
    );
    server.get("/schematics/ai/workspace.json", () =>
      helper.response({ versions: ["1.22.7"], limit: 3, remaining: 3 })
    );
  });
}

acceptance("Blueprint gallery page switcher", function (needs) {
  needs.user();
  setupGallery(needs);

  test("switching pages preserves the search and resets catalog pagination", async function (assert) {
    await visit("/schematics?q=cabin&page=2");
    assert.dom(option("all")).isChecked();

    await click(option("favorites"));
    const url = new URL(currentURL(), window.location.origin);
    assert.strictEqual(url.searchParams.get("favorites"), "true");
    assert.strictEqual(url.searchParams.get("q"), "cabin");
    assert.strictEqual(url.searchParams.get("page") || "1", "1");
    assert.dom(option("favorites")).isChecked();

    await click(option("ai"));
    assert.strictEqual(currentURL(), "/schematics/ai");
    assert.dom(option("ai")).isChecked();

    await click(option("all"));
    assert.dom(option("all")).isChecked();
    assert.dom('.vss-search input[name="q"]').hasValue("cabin");
  });
});

acceptance("Blueprint gallery guest page switcher", function (needs) {
  setupGallery(needs);

  test("a direct AI page visit selects AI and offers the public catalog", async function (assert) {
    await visit("/schematics/ai");
    assert.dom(option("ai")).isChecked();
    assert.dom(option("favorites")).doesNotExist();

    await click(option("all"));
    assert.dom(option("all")).isChecked();
    assert.dom(option("favorites")).doesNotExist();
  });
});
