# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Vintage Story AI Builder" do
  let(:user) { Fabricate(:user) }
  let(:provider) { instance_double(DiscourseVsSchematics::AiProvider) }
  let(:plan) do
    {
      name: "Oak cabin",
      reply: "An oak floor",
      operations: [{ block: "game:planks-oak-ns", from: [0, 0, 0], to: [4, 0, 6] }]
    }
  end
  let(:turns) { DiscourseVsSchematics::AiTurn }
  let(:options) do
    { mode: "community", prompt: "Build a cabin", version: "1.22.7", request_id: SecureRandom.uuid }
  end

  def generate(params = options)
    post "/schematics/ai/generate.json", params: params
  end

  before do
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_return(provider)
    allow(provider).to receive(:complete).and_return(plan.to_json)
  end

  it "gates generation, keeps drafts and downloads private, and honors the plugin switch" do
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body).to include("remaining" => nil, "draft" => nil)
    generate
    expect(response).to have_http_status(:forbidden)
    sign_in(user)
    generate
    expect(response).to have_http_status(:ok)
    id = response.parsed_body.dig("draft", "id")
    get "/schematics/ai/#{id}/download"
    expect(response.headers["Content-Disposition"]).to include("Oak%20cabin.vsbp")
    Zip::File.open_buffer(response.body) do |zip|
      expect(zip.read("manifest.json")).to include(user.username)
    end
    sign_in(Fabricate(:user))
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body).to include("draft" => nil, "remaining" => 3)
    get "/schematics/ai/quota.json"
    expect(response.parsed_body).to eq("remaining" => 3, "limit" => 3)
    get "/schematics/ai/#{id}/download"
    expect(response).to have_http_status(:not_found)
    generate(options.merge(parent_id: id))
    expect(response).to have_http_status(:not_found)
    SiteSetting.vsschematics_enabled = false
    get "/schematics/ai/workspace.json"
    expect(response).to have_http_status(:not_found)
  end

  it "replays completed requests, counts revisions across versions and resets at midnight UTC" do
    sign_in(user)
    freeze_time(Time.utc(2026, 12, 6, 23, 55)) do
      generate
      id = response.parsed_body.dig("draft", "id")
      generate
      expect(response.parsed_body).to include("remaining" => 2)
      expect(response.parsed_body.dig("draft", "id")).to eq(id)
      generate(options.merge(parent_id: id, prompt: "Add a porch", request_id: SecureRandom.uuid))
      expect(response.parsed_body.dig("draft", "conversation").size).to eq(2)
      generate(options.merge(version: "1.23.0-pre.3", request_id: SecureRandom.uuid))
      expect(response.parsed_body).to include("remaining" => 0)
      generate(options.merge(request_id: SecureRandom.uuid))
      expect(response).to have_http_status(:too_many_requests)
      expect(provider).to have_received(:complete).exactly(3).times
    end
    freeze_time(Time.utc(2026, 12, 7)) do
      generate(options.merge(request_id: SecureRandom.uuid))
      expect(response.parsed_body).to include("remaining" => 2)
    end
  end

  it "reserves in-flight calls before contacting the provider and releases failed reservations" do
    sign_in(user)
    SiteSetting.vsschematics_ai_daily_limit = 1
    pending = turns.reserve(user, options[:request_id], options[:version], options[:prompt], nil)
    generate
    expect(response).to have_http_status(:conflict)
    generate(options.merge(request_id: SecureRandom.uuid))
    expect(response).to have_http_status(:too_many_requests)
    pending.update_column(:created_at, 30.minutes.ago)
    allow(provider).to receive(:complete).and_return('{"name":"broken"}')
    generate
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body.fetch("remaining")).to eq(1)
    expect(turns.count).to eq(0)
    allow(provider).to receive(:complete).and_raise(DiscourseVsSchematics::AiProvider::Failed)
    generate
    expect(response).to have_http_status(:bad_gateway)
    expect(turns.count).to eq(0)
  end

  it "uses a member's custom endpoint and leaves credentials out of stored drafts and responses" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    endpoint =
      stub_request(:post, "https://models.example.com/v1/chat/completions")
        .with(headers: { "Authorization" => "Bearer test-secret" }) do |req|
          JSON.parse(req.body)["model"] == "builder"
        end
        .to_return(status: 200, body: { choices: [{ message: { content: plan.to_json } }] }.to_json)
    generate(
      options.merge(
        mode: "custom",
        custom: {
          endpoint: "https://models.example.com/v1",
          model: "builder",
          api_key: "test-secret"
        }
      )
    )
    expect(response).to have_http_status(:ok)
    expect(endpoint).to have_been_requested.once
    expect(response.body).not_to include("test-secret")
    expect(turns.sole.attributes.to_json).not_to include("test-secret")
    generate(
      options.merge(
        mode: "custom",
        custom: {
          endpoint: "file:///tmp/model",
          model: "x"
        },
        request_id: SecureRandom.uuid
      )
    )
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "uses the community's configured Discourse AI model for the signed-in member" do
    skip "Discourse AI is optional" unless defined?(::DiscourseAi::Completions::Llm)
    sign_in(user)
    model = Fabricate(:llm_model)
    SiteSetting.discourse_ai_enabled = true
    allow(SiteSetting).to receive(:ai_default_llm_model).and_return(model.id.to_s)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body["community_model"]).to eq(model.display_name)
    DiscourseAi::Completions::Llm.with_prepared_responses(
      [plan.to_json],
      llm: model
    ) do |_, _, _, calls|
      generate
      expect(response).to have_http_status(:ok)
      expect(calls.sole).to include(user: user, feature_name: "vsschematics_ai")
    end
  end
end
