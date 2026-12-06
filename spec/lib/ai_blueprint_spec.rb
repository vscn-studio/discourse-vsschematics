# frozen_string_literal: true

module DiscourseVsSchematics
end
require_relative "../../lib/discourse_vs_schematics/game_catalog"
require_relative "../../lib/discourse_vs_schematics/schematic_tree"
require_relative "../../lib/discourse_vs_schematics/ai_blueprint"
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
      expect(JSON.parse(messages.last[:content]).first["matches"].first).to include(
        "code" => "game:knottedrope-leather"
      )
      JSON.generate(plan)
    end
    expect(
      DiscourseVsSchematics::AiDesigner.generate(new_catalog, provider, "加一个箱子", previous).plan
    ).to eq(plan)
  end
end
