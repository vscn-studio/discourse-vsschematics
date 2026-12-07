# frozen_string_literal: true

module DiscourseVsSchematics
end
require_relative "../../lib/discourse_vs_schematics/game_catalog"
require_relative "../../lib/discourse_vs_schematics/schematic_tree"
require_relative "../../lib/discourse_vs_schematics/ai_blueprint"
require_relative "../../lib/discourse_vs_schematics/ai_provider"
require_relative "../../lib/discourse_vs_schematics/ai_design_response"
require_relative "../../lib/discourse_vs_schematics/ai_designer"

RSpec.describe DiscourseVsSchematics::AiBlueprint do
  let(:catalog) { DiscourseVsSchematics::GameCatalog.for("1.22.7") }
  let(:new_catalog) { DiscourseVsSchematics::GameCatalog.for("1.23.0-pre.3") }
  let(:plan) do
    {
      "name" => "小屋",
      "reply" => "东面有一个木箱。",
      "operations" => [
        { "block" => "game:planks-oak-ns", "from" => [0, 0, 0], "to" => [2, 1, 0] },
        { "block" => "game:air", "from" => [1, 0, 0] },
        {
          "block" => "game:chest-east",
          "from" => [2, 1, 0],
          "contents" => [{ "item" => "game:stick", "count" => 3 }]
        },
        {
          "block" => "game:chiseledblock",
          "from" => [1, 0, 2],
          "voxels" => [{ "block" => "game:rock-granite", "from" => [0, 0, 0], "to" => [15, 7, 15] }]
        },
        { "block" => "game:water-still-7", "from" => [1, 0, 2] }
      ]
    }
  end

  it "uses registered variant IDs, translated names and version-specific item codes" do
    old = catalog.find("block", "game:planks-oak-ns")
    expect(old.fetch("variants")).to include("wood" => "oak", "orientation" => "ns")
    expect(old.fetch("textures").fetch("all")).to include("oak")
    expect(new_catalog.find("block", old.fetch("code")).fetch("id")).not_to eq(old.fetch("id"))
    expect(catalog.search("花岗岩圆石", "block").map { |r| r["code"] }).to include(
      "game:cobblestone-granite"
    )
    expect(catalog.find("item", "game:knottedrope-leather")).to be_nil
    expect(new_catalog.find("item", "game:knottedrope-leather").fetch("kind")).to eq("item")
  end

  it "ships readable registries for every stable 1.22 patch and all three 1.23 previews" do
    versions = (0..7).map { |patch| "1.22.#{patch}" } + (1..3).map { |pre| "1.23.0-pre.#{pre}" }
    expect(DiscourseVsSchematics::GameCatalog::VERSIONS).to contain_exactly(*versions)
    versions.each do |version|
      data = DiscourseVsSchematics::GameCatalog.for(version)
      expect(data.find("block", "game:chest-north")).to include("entity" => "GenericTypedContainer")
      expect(data.find("item", "game:stick").fetch("id")).to be_positive
    end
    before_rename = DiscourseVsSchematics::GameCatalog.for("1.23.0-pre.2")
    expect(before_rename.find("item", "game:measuringtape-leather")).to include("kind" => "item")
    expect(before_rename.find("item", "game:knottedrope-leather")).to be_nil
  end

  it "packs each version's solid/fluid layers, inventories and voxel sidecars into a BuildWright archive" do
    [catalog, new_catalog].each do |data|
      building = described_class.new(plan, data)
      Zip::File.open_buffer(building.archive("玩家")) do |zip|
        read = ->(name) { JSON.parse(zip.get_entry(name).get_input_stream.read) }
        schematic = read.call("schematic.json")
        manifest = read.call("manifest.json")
        expect(manifest).to include(
          "dimensions" => {
            "x" => 3,
            "y" => 2,
            "z" => 3
          },
          "gameVersion" => data.version,
          "author" => "玩家",
          "blockCount" => 7,
          "schematicSha256" => Digest::SHA256.hexdigest(zip.read("schematic.json"))
        )
        expect(schematic["Indices"]).not_to include(1)
        expect(schematic["Indices"].count(2049)).to eq(2)
        expect(schematic["ItemCodes"]).to eq(
          data.find("item", "game:stick")["id"].to_s => "game:stick"
        )
        expect(read.call("blockentities.json").map { |r| r["treeAscii85"] }).to match_array(
          schematic["BlockEntities"].values
        )
        carving = read.call("chisel.json").first
        expect(carving["voxelCuboids"]).to eq([0xf7f000])
        expect(schematic["BlockCodes"][carving["blockIds"].first.to_s]).to eq("game:rock-granite")
        expect(building.preview.fetch(:blockIds)).to eq(schematic["BlockIds"])
      end
    end
  end

  it "rejects hallucinated codes, cross-version items, invalid coordinates and oversized work before export" do
    invalid = [
      { "block" => "game:stick", "from" => [1, 2, 3] },
      {
        "block" => "game:chest-east",
        "from" => [0, 0, 0],
        "contents" => [{ "item" => "game:knottedrope-leather" }]
      },
      { "block" => "game:rock-granite", "from" => [64, 0, 0] },
      {
        "block" => "game:chiseledblock",
        "from" => [0, 0, 0],
        "voxels" => [{ "block" => "game:rock-granite", "from" => [16, 0, 0] }]
      },
      { "block" => "game:rock-granite", "from" => [0, 0, 0], "to" => [63, 63, 63] }
    ]
    invalid.each do |op|
      expect { described_class.new(plan.merge("operations" => [op]), catalog) }.to raise_error(
        described_class::Invalid
      )
    end
  end

  it "exports decorations in their native face layer and removes them when the support is carved away" do
    decor = { "block" => "game:overlay-gravel-dry1", "from" => [0, 0, 0], "face" => "up" }
    operations = plan["operations"] + [decor]
    blueprint = described_class.new(plan.merge("operations" => operations), catalog)
    id = catalog.find("block", decor["block"]).fetch("id")
    expect(blueprint.schematic["DecorIds"]).to eq([(4 << 24) | id])
    expect(blueprint.schematic["DecorIndices"]).to eq([0])
    expect(blueprint.preview[:palette][id]).to include("code" => decor["block"])
    operations << { "block" => "game:air", "from" => [0, 0, 0] }
    expect(
      described_class.new(plan.merge("operations" => operations), catalog).schematic["DecorIds"]
    ).to be_empty
  end

  it "retrieves materials for the model and passes a prior design into the next turn" do
    provider = double
    previous = double(plan: plan, conversation: [{ prompt: "做一间小屋", reply: "完成" }])
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages.first[:content])["previous"]).to eq(plan)
      '{"lookup":[{"q":"knottedrope-leather","kind":"item"}]}'
    end
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages.last[:content]).dig("results", 0, "matches", 0)).to include(
        "code" => "game:knottedrope-leather"
      )
      JSON.generate(plan)
    end
    expect(
      DiscourseVsSchematics::AiDesigner.generate(new_catalog, provider, "加一个箱子", previous).plan
    ).to eq(plan)
  end

  it "normalizes wrapped model output, both corners and nested materials in a single call" do
    provider = double
    plan["operations"][2]["contents"] << { "block" => "game:glass-plain" }
    raw = JSON.parse(plan.to_json)
    floor, air, chest, carving = raw.fetch("operations")
    floor.merge!("block" => "  PLANKS-OAK-NS ", "from" => [2, 0, 0], "to" => [0, 1, 0])
    air["block"] = "AIR"
    chest["contents"].first["item"] = " Game:Stick "
    chest["contents"].last["block"] = "Glass-Plain"
    carving["voxels"].first.merge!("block" => "Rock-Granite", "from" => [15, 0, 15], "to" => [0, 7, 0])
    expect(provider).to receive(:complete).once.and_return("这是蓝图。\n```json\n#{raw.to_json}\n```\n完成。")

    building = DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil, repair_attempts: 0)
    expect(building.plan).to eq(plan)
    expect(building.preview).to eq(described_class.new(plan, catalog).preview)
  end

  it "rejects incomplete or multiple documents, out-of-range corners and items from another version" do
    provider = double
    out_of_bounds = { "block" => "ROCK-GRANITE", "from" => [64, 0, 0], "to" => [0, 0, 0] }
    unavailable_item = {
      "block" => "chest-east", "from" => [0, 0, 0], "contents" => [{ "item" => "KNOTTEDROPE-LEATHER" }]
    }
    [
      ["```json\n#{plan.to_json.chop}\n```", { reason: "json" }],
      ["#{plan.to_json}\n#{plan.to_json}", { reason: "json" }],
      [[plan].to_json, { reason: "format" }],
      [plan.merge("operations" => [out_of_bounds]).to_json, { reason: "coordinates", operation: 1, limit: 63 }],
      [plan.merge("operations" => [unavailable_item]).to_json,
       { reason: "unknown_item", code: "game:knottedrope-leather", operation: 1 }]
    ].each do |raw, details|
      expect(provider).to receive(:complete).once.and_return(raw)
      expect {
        DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil, repair_attempts: 0)
      }.to raise_error(described_class::Invalid) { |e| expect(e.details).to eq(details) }
    end
  end

  it "suggests same-version, same-kind alternatives for distinct unknown materials in a single correction" do
    provider = double
    raw = JSON.parse(plan.to_json)
    raw["operations"].first["block"] = "PLANKS-OAK"
    raw["operations"][2]["contents"] = [{ "item" => "game:stick-wood" }, { "block" => "planks-oak" }]
    expect(provider).to receive(:complete).ordered.and_return(raw.to_json)
    expect(provider).to receive(:complete).ordered do |_, messages|
      feedback = JSON.parse(messages.last.fetch(:content))
      expect(feedback.fetch("correct_design")).to include("operations[0]", "game:planks-oak")
      suggestions = feedback.fetch("material_suggestions")
      expect(suggestions.map { |s| s.values_at("kind", "unknown") }).to contain_exactly(
        %w[block game:planks-oak], %w[item game:stick-wood]
      )
      suggestions.each do |s|
        codes = s.fetch("candidates")
        expect(codes.size).to be_between(1, 4)
        expect(codes).to all(satisfy { |code| catalog.find(s.fetch("kind"), code) })
      end
      expect(suggestions.first.fetch("candidates")).to include("game:planks-oak-ns")
      plan.to_json
    end
    building = DiscourseVsSchematics::AiDesigner.generate(
      catalog, provider, "小屋", nil, lookup_rounds: 0, repair_attempts: 1
    )
    expect(building.plan).to eq(plan)
  end

  it "finds materials inside Chinese sentences and ignores dimensions in the initial palette" do
    matches = catalog.search("做一间 7 × 9 的花岗岩圆石小屋，箱子里放三根木棍")
    expect(matches.map { |r| r["code"] }).to include("game:cobblestone-granite", "game:stick")
    expect(catalog.search("7 × 9")).to be_empty
    expect(catalog.search("7x9")).to be_empty
    expect(catalog.search("门", "block").map { |r| r["zh"] }).to all(include("门"))
    expect(catalog.search("game:water-still-7", "block").map { |r| r["code"] }).to eq(["game:water-still-7"])
  end

  it "pinpoints the invalid operation, repairs an incremental revision and preserves the parent" do
    provider = double
    phases = []
    parent = double(plan: plan, conversation: [])
    added = { "block" => "game:glass-plain", "from" => [3, 1, 0] }
    revision = plan.except("operations").merge("append_operations" => [added])
    expect(provider).to receive(:complete).ordered do |_, messages, &on_content|
      expect(JSON.parse(messages.first[:content])["detail"]).to include("roofline")
      on_content.call
      revision.merge("append_operations" => [added.merge("block" => "game:invented")]).to_json
    end
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages.last[:content]).fetch("correct_design")).to include("operations[5]", "game:invented")
      revision.to_json
    end
    result = DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "加一扇窗", parent, detail_level: "detailed") do |phase|
      phases << phase
    end
    expect(result.plan["operations"]).to eq(plan["operations"] + [added])
    expect(parent.plan["operations"].size).to eq(5)
    expect(phases).to eq(%w[running receiving repairing])
  end

  it "bounds lookups and malformed JSON repairs, including when repairs are disabled" do
    provider = double
    designer = DiscourseVsSchematics::AiDesigner
    expect(provider).to receive(:complete).twice.and_return('{"lookup":[{"q":"oak"}]}', '{"name":')
    expect {
      designer.generate(catalog, provider, "hut", nil, lookup_rounds: 0, repair_attempts: 1)
    }.to raise_error(described_class::Invalid, /malformed/)

    expect(provider).to receive(:complete).once.and_return('{"name":')
    expect {
      designer.generate(catalog, provider, "hut", nil, repair_attempts: 0)
    }.to raise_error(described_class::Invalid)
  end

  it "resumes a cut-off museum at the last complete fill, including compact cuboids and nested data" do
    provider = double
    title = '万物典藏馆「{标本}」'
    complete = [
      ["game:stonebricks-granite", 0, 0, 0, 30, 0, 24],
      { "block" => "game:chest-east", "from" => [12, 1, 22], "contents" => [{ "item" => "game:stick" }] }
    ]
    partial = { name: title, reply: '保留 "木架" 与 [展位]', operations: complete }.to_json.delete_suffix("]}")
    expect(provider).to receive(:complete).ordered.and_return(
      "<think>先比较 [两翼] 和 {\"布局\":1}。</think>\n```json\n#{partial},{\"block\":\"game:pla"
    )
    expect(provider).to receive(:complete).ordered do |_, messages|
      feedback = JSON.parse(messages.last[:content])
      expect(feedback.fetch("completed_operations")).to eq(2)
      expect(feedback.fetch("correct_design")).to include("remaining_operations")
      { remaining_operations: [["game:planks-oak-ns", 1, 1, 2]] }.to_json
    end

    building = DiscourseVsSchematics::AiDesigner.generate(
      catalog, provider, "请生成可下载的万物典藏馆，31×25，六个展区。", nil, detail_level: "simple"
    )
    expect(building.dimensions).to eq(x: 31, y: 2, z: 25)
    expect(building.plan.fetch("name")).to eq(title)
    expect(building.plan.fetch("operations")).to eq([
      { "block" => "game:stonebricks-granite", "from" => [0, 0, 0], "to" => [30, 0, 24] },
      complete.last,
      { "block" => "game:planks-oak-ns", "from" => [1, 1, 2] }
    ])
  end

  it "reads the final JSON after a reasoning preamble containing brackets" do
    provider = double
    expect(provider).to receive(:complete).once.and_return(
      "<think>Example: {\"operations\":[1]}</think>\n```json\n#{plan.to_json}\n```"
    )
    result = DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil, repair_attempts: 0)
    expect(result.plan).to eq(plan)
  end

  it "continues two truncated revision responses and appends each placement to the parent once" do
    provider = double
    previous = double(plan: plan, conversation: [])
    additions = plan.fetch("operations").values_at(0, 2, 3)
    first = { name: "改建", reply: "加盖展厅", append_operations: [additions.first] }.to_json.delete_suffix("]}")
    second = { remaining_operations: [additions[1]] }.to_json.delete_suffix("]}")
    expect(provider).to receive(:complete).ordered.and_raise(DiscourseVsSchematics::AiProvider::OutputLimit.new(first))
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages.last.fetch(:content)).fetch("completed_operations")).to eq(1)
      second + ',{"block":"game:chiseledblock","voxels":[{"block":"cut'
    end
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages[-2].fetch(:content)).fetch("append_operations")).to eq(additions.first(2))
      { remaining_operations: [additions.last] }.to_json
    end
    building = DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "加盖展厅", previous, repair_attempts: 2)
    expect(building.plan.fetch("operations")).to eq(plan.fetch("operations") + additions)
    expect(plan.fetch("operations").size).to eq(5)
  end

  it "accepts a complete replacement after truncation and validates materials in a continued design" do
    provider = double
    first = plan.merge("operations" => [["game:unregistered", 0, 0, 0]]).to_json.delete_suffix("]}")
    allow(provider).to receive(:complete).and_return(first, { remaining_operations: [] }.to_json)
    expect {
      DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil)
    }.to raise_error(described_class::Invalid) { |e|
      expect(e.details).to eq(reason: "unknown_block", code: "game:unregistered", operation: 1)
    }
    expect(provider).to receive(:complete).twice.and_return(first, plan.to_json)
    expect(DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil).plan).to eq(plan)
  end

  it "enforces the size and operation limits on the combined response" do
    parser = DiscourseVsSchematics::AiDesignResponse.new
    limit = described_class::MAX_OPERATIONS
    fill = ["game:glass-plain", 0, 0, 0]
    prefix = plan.merge("operations" => [fill] * limit).to_json.delete_suffix("]}")
    expect { parser.parse(prefix) }.to raise_error(described_class::Invalid)
    expect { parser.parse({ remaining_operations: [fill] }.to_json) }.to raise_error(described_class::Invalid) { |e|
      expect(e.details).to eq(reason: "operations", limit: limit)
    }

    large = { "block" => "a" * (DiscourseVsSchematics::AiDesignResponse::MAX_BYTES / 2) }
    prefix = plan.merge("operations" => [large]).to_json.delete_suffix("]}")
    expect { parser.parse(prefix) }.to raise_error(described_class::Invalid)
    expect { parser.parse({ remaining_operations: [large] }.to_json) }.to raise_error(described_class::Invalid)
  end

  it "never uses a reasoning-only reply, adjacent documents or an unsolicited remainder as a blueprint" do
    provider = double
    ["<think>#{plan.to_json}", plan.to_json + plan.to_json.chop, '{"remaining_operations":[]}'].each do |bad|
      expect(provider).to receive(:complete).ordered.and_return(bad)
      expect(provider).to receive(:complete).ordered do |_, messages|
        expect(JSON.parse(messages.last.fetch(:content))).not_to have_key("completed_operations")
        plan.to_json
      end
      expect(DiscourseVsSchematics::AiDesigner.generate(catalog, provider, "小屋", nil).plan).to eq(plan)
    end
  end
end
