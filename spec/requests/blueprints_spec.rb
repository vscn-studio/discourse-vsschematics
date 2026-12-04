# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe "Vintage Story blueprint gallery" do
  let(:owner) { Fabricate(:user) }
  let(:viewer) { Fabricate(:user) }
  let(:blueprints) { DiscourseVsSchematics::Blueprint }
  let(:assets) { DiscourseVsSchematics::Asset }

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      FileUtils.cp(
        Dir[File.expand_path("../fixtures/buildwright/*", __dir__)],
        dir
      )
      # The mesh and PNGs come from BlueprintPreviewExportSmoke in BuildWright.
      Zip::File.open(path("彩窗小屋.vsbp"), create: true) do |zip|
        %w[
          manifest.json
          schematic.json
          blockentities.json
          chisel.json
        ].each do |name|
          zip.get_output_stream(name) do |io|
            io.write(name.include?("entities") ? "[]" : "{}")
          end
        end
      end
      example.run
    end
  end

  before { SiteSetting.vsschematics_enabled = true }

  def path(name)
    File.join(@dir, name)
  end

  def publish(**params)
    parts =
      Dir
        .children(@dir)
        .map do |name|
          Rack::Test::UploadedFile.new(
            path(name),
            "application/octet-stream",
            true
          )
        end
    post "/schematics/publish.json", params: { files: parts, **params }
  end

  def rewrite_manifest
    manifest = JSON.parse(File.read(path("preview.json")))
    yield manifest
    File.write(path("preview.json"), JSON.generate(manifest))
  end

  it "publishes one package, serves exact bytes and finds it by blueprint author" do
    sign_in(owner)
    expect { publish }.to change(blueprints, :count).by(1).and change(
            assets,
            :count
          ).by(6)
    expect(response).to have_http_status(:created)
    base = "/schematics/#{response.parsed_body.fetch("id")}"
    get "/schematics/catalog.json", params: { q: "builder" }
    expect(
      response.parsed_body.fetch("items").sole.dig("manifest", "name")
    ).to eq("彩窗小屋")
    get "#{base}/details.json"
    expect(response.parsed_body).to include(
      "uploader" => owner.username,
      "can_delete" => true
    )
    %w[
      preview.mesh
      preview.json
      atlas-0.png
      atlas-1.png
      atlas-2.png
    ].each do |name|
      get "#{base}/assets/#{name}"
      expect(response).to have_http_status(:ok)
      expect(response.body.b).to eq(File.binread(path(name)))
    end
    get "#{base}/download"
    expect(response.body.b).to eq(File.binread(path("彩窗小屋.vsbp")))
    expect(response.headers["Content-Disposition"]).to start_with("attachment")
    get "#{base}/assets/atlas-99.png"
    expect(response).to have_http_status(:not_found)
  end

  it "publishes edited details and lets the uploader revise them without replacing the export" do
    sign_in(owner)
    publish(
      details: {
        name: "Hill house",
        author: "Architect",
        description: "First draft"
      }
    )
    expect(response).to have_http_status(:created)
    base = "/schematics/#{response.parsed_body.fetch("id")}"
    get "#{base}/details.json"
    expect(response.parsed_body.fetch("can_edit")).to be(true)
    expect(response.parsed_body.fetch("manifest")).to include(
      "name" => "Hill house",
      "author" => "Architect",
      "description" => "First draft"
    )
    patch "#{base}.json",
          params: {
            details: {
              name: "Courtyard",
              description: "",
              blueprintFile: "other.vsbp"
            }
          }
    expect(response).to have_http_status(:no_content)
    get "/schematics/catalog.json", params: { q: "Courtyard" }
    expect(
      response.parsed_body.fetch("items").sole.fetch("manifest")
    ).to include(
      "name" => "Courtyard",
      "author" => "Architect",
      "description" => "",
      "blueprintFile" => "彩窗小屋.vsbp"
    )
    get "#{base}/assets/preview.json"
    expect(response.body.b).to eq(File.binread(path("preview.json")))
    get "#{base}/download"
    expect(response.body.b).to eq(File.binread(path("彩窗小屋.vsbp")))
  end

  it "rejects invalid details atomically during publishing and editing" do
    sign_in(owner)
    expect { publish(details: { name: " " }) }.not_to change(blueprints, :count)
    expect(response).to have_http_status(:bad_request)
    publish
    item = blueprints.sole
    original = item.manifest
    patch "/schematics/#{item.id}.json",
          params: {
            details: {
              name: "Changed",
              description: ["invalid"]
            }
          }
    expect(response).to have_http_status(:bad_request)
    expect(item.reload.manifest).to eq(original)
  end

  it "allows staff to manage existing uploads and denies edits from other users" do
    sign_in(owner)
    publish
    base = "/schematics/#{response.parsed_body.fetch("id")}"
    sign_in(viewer)
    get "#{base}/details.json"
    expect(response.parsed_body).to include(
      "can_edit" => false,
      "can_delete" => false
    )
    patch "#{base}.json", params: { details: { name: "Unauthorized" } }
    expect(response).to have_http_status(:forbidden)
    expect(blueprints.sole.manifest.fetch("name")).to eq("彩窗小屋")
    %i[moderator admin].each do |role|
      sign_in(Fabricate(role))
      get "#{base}/details.json"
      expect(response.parsed_body).to include(
        "can_edit" => true,
        "can_delete" => true
      )
      patch "#{base}.json", params: { details: { description: role.to_s } }
      expect(response).to have_http_status(:no_content)
      expect(blueprints.sole.manifest.fetch("description")).to eq(role.to_s)
      expect(blueprints.sole.user_id).to eq(owner.id)
    end
    delete "#{base}.json"
    expect(response).to have_http_status(:no_content)
  end

  it "rejects a stale checksum, missing atlas, mismatched texture IDs and invalid indices atomically" do
    sign_in(owner)
    mesh = File.binread(path("preview.mesh"))
    File.binwrite(path("preview.mesh"), mesh + "x")
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    File.binwrite(path("preview.mesh"), mesh)
    atlas = File.binread(path("atlas-1.png"))
    File.unlink(path("atlas-1.png"))
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    File.binwrite(path("atlas-1.png"), atlas)
    rewrite_manifest { |m| m.fetch("atlases")[0]["textureId"] = 42 }
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    vertex_count = mesh.byteslice(8, 4).unpack1("l<")
    mesh[28 + 24 * vertex_count, 4] = [vertex_count].pack("l<")
    File.binwrite(path("preview.mesh"), mesh)
    rewrite_manifest do |m|
      m.fetch("atlases")[0]["textureId"] = 17
      m["meshSha256"] = Digest::SHA256.hexdigest(mesh)
    end
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    expect(blueprints.count).to eq(0)
    expect(assets.count).to eq(0)
  end

  it "keeps favorites idempotent and private to their owner and cascades blueprint deletion" do
    sign_in(owner)
    publish
    base = "/schematics/#{response.parsed_body.fetch("id")}"
    sign_in(viewer)
    2.times { put "#{base}/favorite.json" }
    expect(response.parsed_body).to eq(
      "favorited" => true,
      "favorite_count" => 1
    )
    get "/schematics/catalog.json", params: { favorites: true }
    expect(response.parsed_body.fetch("items").sole).to include(
      "favorited" => true,
      "can_delete" => false
    )
    delete "#{base}.json"
    expect(response).to have_http_status(:forbidden)
    2.times { delete "#{base}/favorite.json" }
    expect(response.parsed_body).to eq(
      "favorited" => false,
      "favorite_count" => 0
    )
    put "#{base}/favorite.json"
    sign_in(owner)
    get "/schematics/catalog.json", params: { favorites: true }
    expect(response.parsed_body.fetch("items")).to be_empty
    delete "#{base}.json"
    expect(response).to have_http_status(:no_content)
    expect(assets.count).to eq(0)
    expect(DiscourseVsSchematics::Favorite.count).to eq(0)
  end

  it "rejects a damaged PNG and an invalid blueprint archive before storing any files" do
    sign_in(owner)
    atlas = File.binread(path("atlas-0.png"))
    corrupt = atlas.dup
    offset = corrupt.index("IDAT") + 4
    corrupt.setbyte(offset, corrupt.getbyte(offset) ^ 1)
    File.binwrite(path("atlas-0.png"), corrupt)
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    File.binwrite(path("atlas-0.png"), atlas)
    File.binwrite(path("彩窗小屋.vsbp"), "invalid archive")
    publish
    expect(response).to have_http_status(:unprocessable_entity)
    expect(assets.count).to eq(0)
    expect(blueprints.count).to eq(0)
  end

  it "allows anonymous browsing, requires login for changes and honors the site setting" do
    get "/schematics/catalog.json"
    expect(response).to have_http_status(:ok)
    publish
    expect(response.status).to be_in([403, 404])
    patch "/schematics/1.json", params: { details: { name: "Changed" } }
    expect(response.status).to be_in([403, 404])
    put "/schematics/1/favorite.json"
    expect(response.status).to be_in([403, 404])
    SiteSetting.vsschematics_enabled = false
    get "/schematics/catalog.json"
    expect(response).to have_http_status(:not_found)
  end
end
