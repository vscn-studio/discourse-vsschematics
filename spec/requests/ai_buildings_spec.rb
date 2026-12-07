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
  let(:worker) { Jobs::VsschematicsGenerateBlueprint }
  let(:checker) { Jobs::VsschematicsCheckGeneration }
  let(:options) do
    { mode: "community", prompt: "Build a cabin", version: "1.22.7", request_id: SecureRandom.uuid }
  end

  def generate(params = options)
    post "/schematics/ai/generate.json", params: params
  end

  def check_generation(request_id = options[:request_id])
    get "/schematics/ai/requests/#{request_id}.json"
  end

  def perform_job
    worker.new.execute(worker.jobs.last.fetch("args").sole.with_indifferent_access)
  end

  def generate_and_finish(params = options)
    generate(params)
    expect(response).to have_http_status(:accepted)
    perform_job
    check_generation(params[:request_id])
  end

  before do
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_return(provider)
    allow(provider).to receive(:job_token).and_return(nil)
    allow(provider).to receive(:complete).and_return(plan.to_json)
  end

  it "gates generation, keeps drafts and downloads private, and honors the plugin switch" do
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body).to include("remaining" => nil, "draft" => nil)
    generate
    expect(response).to have_http_status(:forbidden)
    check_generation
    expect(response).to have_http_status(:forbidden)
    sign_in(user)
    generate_and_finish
    expect(response).to have_http_status(:ok)
    id = response.parsed_body.dig("draft", "id")
    get "/schematics/ai/#{id}/download"
    expect(response.headers["Content-Disposition"]).to include("Oak%20cabin.vsbp")
    Zip::File.open_buffer(response.body) do |zip|
      expect(zip.read("manifest.json")).to include(user.username)
    end
    sign_in(Fabricate(:user))
    check_generation
    expect(response).to have_http_status(:not_found)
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

  it "replays completed requests and charges for revisions across versions and calendar days" do
    sign_in(user)
    freeze_time(Time.utc(2026, 12, 6, 23, 55)) do
      generate_and_finish
      id = response.parsed_body.dig("draft", "id")
      generate
      expect(response.parsed_body).to include("remaining" => 2)
      expect(response.parsed_body.dig("draft", "id")).to eq(id)
      generate_and_finish(
        options.merge(parent_id: id, prompt: "Add a porch", request_id: SecureRandom.uuid)
      )
      expect(response.parsed_body.dig("draft", "conversation").size).to eq(2)
      generate_and_finish(options.merge(version: "1.23.0-pre.3", request_id: SecureRandom.uuid))
      expect(response.parsed_body).to include("remaining" => 0)
      generate(options.merge(request_id: SecureRandom.uuid))
      expect(response).to have_http_status(:too_many_requests)
      expect(provider).to have_received(:complete).exactly(3).times
    end
    freeze_time(Time.utc(2026, 12, 7)) do
      generate(options.merge(request_id: SecureRandom.uuid))
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body).to include("remaining" => 0)
      generate
      expect(response.parsed_body).to include("status" => "completed", "remaining" => 0)
    end
  end

  it "acknowledges slow generations, resumes on reopen and runs a replayed request only once" do
    sign_in(user)
    SiteSetting.vsschematics_ai_initial_credits = 1
    generate
    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body).to include("status" => "pending", "phase" => "queued", "remaining" => 0)
    expect(worker.jobs.sole.fetch("queue")).to eq("vsschematics_ai")
    expect(checker.jobs.sole.fetch("queue")).to eq("vsschematics_ai")
    generate
    expect(response).to have_http_status(:accepted)
    expect(worker.jobs.size).to eq(1)
    expect(provider).not_to have_received(:complete)
    generate(options.merge(prompt: "Another building"))
    expect(response).to have_http_status(:conflict)
    generate(options.merge(request_id: SecureRandom.uuid))
    expect(response).to have_http_status(:too_many_requests)

    freeze_time(2.minutes.from_now) do
      get "/schematics/ai/workspace.json"
      expect(response.parsed_body.fetch("generation")).to include(
        "status" => "pending",
        "version" => options[:version],
        "prompt" => options[:prompt],
        "request_id" => options[:request_id]
      )
      check_generation
      expect(response.parsed_body).to include("status" => "pending")
      perform_job
      perform_job
      expect(provider).to have_received(:complete).once
      check_generation
      expect(response.parsed_body).to include("status" => "completed", "remaining" => 0)
      expect(response.parsed_body.dig("draft", "name")).to eq("Oak cabin")
      get "/schematics/ai/workspace.json"
      expect(response.parsed_body["generation"]).to be_nil
      expect(response.parsed_body.dig("draft", "name")).to eq("Oak cabin")
    end
  end

  it "releases failed or abandoned reservations and prevents expired jobs from running" do
    sign_in(user)
    SiteSetting.vsschematics_ai_initial_credits = 1
    generate
    abandoned = turns.sole
    abandoned.update!(updated_at: (turns::PENDING_LIFETIME + 1.minute).ago)
    check_generation
    expect(response.parsed_body).to include("error_code" => "queue_timeout", "remaining" => 1)
    perform_job
    expect(provider).not_to have_received(:complete)
    abandoned.update_columns(started_at: 1.hour.ago)
    check_generation
    expect(response.parsed_body).to include("error_code" => "worker_interrupted", "remaining" => 1)
    allow(provider).to receive(:complete).and_return('{"name":"broken"}')
    generate_and_finish(options.merge(request_id: SecureRandom.uuid))
    expect(response.parsed_body).to include("status" => "failed", "remaining" => 1)
    allow(provider).to receive(:complete).and_raise(DiscourseVsSchematics::AiProvider::Failed)
    generate_and_finish(options.merge(request_id: SecureRandom.uuid))
    expect(response.parsed_body).to include("status" => "failed", "remaining" => 1)
    expect(turns.completed).to be_empty
  end

  it "returns the allowance if the queue cannot accept the job" do
    sign_in(user)
    allow(checker).to receive(:schedule).and_raise(IOError)
    allow(Jobs).to receive(:enqueue).and_call_original
    allow(Jobs).to receive(:enqueue).with(:vsschematics_generate_blueprint, anything).and_raise(
      IOError
    )
    generate
    expect(response.parsed_body).to include("status" => "failed", "remaining" => 3)
    expect(turns.sole.error_code).to eq("queue_failed")
  end

  it "releases the credit and localizes the failed operation when polling and reopening a workspace" do
    sign_in(user)
    SiteSetting.allow_user_locale = true
    user.update!(locale: "zh_CN")
    SiteSetting.vsschematics_ai_repair_attempts = 1
    unknown = { block: "game:planks-oak", from: [0, 1, 0] }
    allow(provider).to receive(:complete).and_return(plan.merge(operations: plan[:operations] + [unknown]).to_json)

    generate_and_finish
    expect(provider).to have_received(:complete).twice
    expect(turns.sole.validation_error).to eq(
      "reason" => "unknown_block", "operation" => 2, "code" => "game:planks-oak"
    )
    expect(response.parsed_body).to include("status" => "failed", "error_code" => "invalid_plan", "remaining" => 3)
    message = response.parsed_body.fetch("error")
    expect(message).to include("1.22.7", "第 2 个操作", "game:planks-oak", "未扣积分")
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body.fetch("generation")).to include("error" => message, "prompt" => options[:prompt])

    user.update!(locale: "en")
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body.dig("generation", "error")).to include("Operation 2", "1.22.7", "game:planks-oak")
    expect(response.parsed_body).to include("remaining" => 3, "draft" => nil)
  end

  it "records only the reason for malformed material names and supports failures from older workers" do
    sign_in(user)
    SiteSetting.vsschematics_ai_repair_attempts = 0
    invalid = { block: "not a material <raw model text>", from: [0, 0, 0] }
    allow(provider).to receive(:complete).and_return(plan.merge(operations: [invalid]).to_json)
    generate_and_finish
    turn = turns.sole
    expect(turn.validation_error).to eq("reason" => "material", "operation" => 1)
    expect(response.body).not_to include("raw model text")

    turn.update!(validation_error: nil)
    check_generation
    expect(response.parsed_body).to include(
      "status" => "failed", "error_code" => "invalid_plan",
      "error" => I18n.t("vsschematics.ai_errors.invalid_plan"), "remaining" => 3
    )
  end

  it "loads a saved draft independently of geometry and serves its private preview from cache" do
    sign_in(user)
    generate(options.merge(detail_level: "detailed"))
    perform_job
    turn = turns.sole
    get "/schematics/ai/workspace.json", params: { include_preview: false }
    expect(response.parsed_body.fetch("draft")).to include("id" => turn.id, "detail_level" => "detailed")
    expect(response.parsed_body.fetch("draft")).not_to have_key("preview")
    get "/schematics/ai/requests/#{turn.request_id}.json", params: { include_preview: false }
    expect(response.parsed_body.fetch("draft")).not_to have_key("preview")

    allow(Discourse).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    expect(DiscourseVsSchematics::AiBlueprint).to receive(:new).once.and_call_original
    2.times do
      get "/schematics/ai/#{turn.id}/preview.json"
      expect(response.parsed_body.fetch("indices").size).to eq(35)
    end
    sign_in(Fabricate(:user))
    get "/schematics/ai/#{turn.id}/preview.json"
    expect(response).to have_http_status(:not_found)
  end

  it "restores generation options and applies site budgets to a single reservation" do
    sign_in(user)
    SiteSetting.vsschematics_ai_default_detail = "simple"
    SiteSetting.vsschematics_ai_lookup_rounds = 0
    SiteSetting.vsschematics_ai_repair_attempts = 1
    generate(options.merge(detail_level: "unknown"))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(turns.count).to eq(0)
    generate
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body.fetch("generation")).to include("detail_level" => "simple")
    expect(response.parsed_body.fetch("default_detail")).to eq("simple")
    generate(options.merge(detail_level: "detailed"))
    expect(response).to have_http_status(:conflict)
    expect(provider).to receive(:complete).ordered do |_, messages|
      expect(JSON.parse(messages.first.fetch(:content))).to include("lookup_rounds_left" => 0)
      "incomplete"
    end
    expect(provider).to receive(:complete).ordered do
      check_generation
      expect(response.parsed_body).to include("phase" => "repairing", "remaining" => 2)
      plan.to_json
    end
    perform_job
    check_generation
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
    expect(turns.sole.plan).to eq(plan.as_json)
    generate
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
  end

  it "recovers a lost delivery and respects a live worker's database session" do
    sign_in(user)
    generate
    original = worker.jobs.sole.fetch("args").sole.with_indifferent_access
    recovery = checker.jobs.sole.fetch("args").sole.with_indifferent_access
    turn = turns.sole
    turn.update!(started_at: 4.minutes.ago, updated_at: 4.minutes.ago)

    # Rails transactional fixtures can share a connection across test threads.
    # Open a separate PostgreSQL session, as a second Sidekiq process would.
    config = ActiveRecord::Base.connection.raw_connection.conninfo_hash.compact_blank
    PG.connect(config) do |other_worker|
      other_worker.exec_params(
        "SELECT pg_advisory_lock(hashtextextended($1, 0))",
        ["vsschematics:ai-turn:#{turn.id}"]
      )
      check_generation
      expect(response.parsed_body.fetch("phase")).to eq("running")
      checker.new.execute(recovery)
      worker.new.execute(original)
      expect(worker.jobs.size).to eq(1)
      expect(provider).not_to have_received(:complete)
    end

    checker.new.execute(recovery)
    expect(worker.jobs.size).to eq(2)
    perform_job
    worker.new.execute(original)
    expect(provider).to have_received(:complete).once
    expect { checker.new.execute(recovery) }.not_to change { checker.jobs.size }
    check_generation
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
  end

  it "runs when either immediate delivery or scheduling succeeds" do
    sign_in(user)
    allow(Jobs).to receive(:enqueue).and_call_original
    allow(Jobs).to receive(:enqueue).with(:vsschematics_generate_blueprint, anything).and_raise(IOError)
    generate
    expect(response).to have_http_status(:accepted)
    recovery = checker.jobs.sole.fetch("args").sole.with_indifferent_access
    allow(Jobs).to receive(:enqueue).with(:vsschematics_generate_blueprint, anything).and_call_original
    checker.new.execute(recovery)
    perform_job
    check_generation
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)

    allow(checker).to receive(:schedule).and_raise(IOError)
    generate_and_finish(options.merge(request_id: SecureRandom.uuid))
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 1)
  end

  it "recovers scheduled and ready legacy jobs once with the original site's payload" do
    sign_in(user)
    allow(provider).to receive(:job_token).and_return("first-encrypted-token", "second-encrypted-token")
    generate
    generate(options.merge(request_id: SecureRandom.uuid))
    scheduled = checker.jobs.first.merge("queue" => "default")
    ready = worker.jobs.last.merge("queue" => "default")
    other_site = ready.deep_dup
    other_site.fetch("args").sole.merge!("current_site_id" => "another-forum", "custom" => "other-token")

    scheduled_jobs = instance_double(Sidekiq::ScheduledSet)
    allow(Sidekiq::ScheduledSet).to receive(:new).and_return(scheduled_jobs)
    allow(scheduled_jobs).to receive(:scan).with("Jobs::Vsschematics").and_return(
      [Sidekiq::JobRecord.new(other_site), Sidekiq::JobRecord.new(scheduled)]
    )
    allow(Sidekiq::Queue).to receive(:new).with("default").and_return(
      [Sidekiq::JobRecord.new(scheduled), Sidekiq::JobRecord.new(ready)]
    )

    Jobs::VsschematicsRecoverLegacyQueue.new.execute_onceoff({})
    recovered = checker.jobs.drop(2)
    expect(recovered.pluck("args")).to eq([scheduled.fetch("args"), ready.fetch("args")])
    expect(recovered).to all(include("queue" => "vsschematics_ai"))
    expect(recovered.none? { |job| job.key?("at") }).to be(true)
  end

  it "reports early pickup delays using the AI queue's consumers and actual latency" do
    sign_in(user)
    generate
    turn = turns.sole
    turn.update!(created_at: 30.seconds.ago)
    allow(Discourse).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(Sidekiq).to receive(:paused?).and_return(true)
    check_generation
    expect(response.parsed_body).to include("phase" => "queue_paused", "status" => "pending")
    Discourse.cache.clear
    allow(Sidekiq).to receive(:paused?).and_return(false)
    ordinary = instance_double(Sidekiq::Process, queues: %w[default], stopping?: false)
    quiet = instance_double(Sidekiq::Process, queues: %w[vsschematics_ai], stopping?: true)
    allow(Sidekiq::ProcessSet).to receive(:new).with(false).and_return([ordinary, quiet])
    check_generation
    expect(response.parsed_body.fetch("phase")).to eq("queue_offline")
    Discourse.cache.clear
    server = instance_double(Sidekiq::Process, queues: %w[default vsschematics_ai], stopping?: false)
    allow(Sidekiq::ProcessSet).to receive(:new).with(false).and_return([server])
    queue = instance_double(Sidekiq::Queue, latency: 0)
    allow(Sidekiq::Queue).to receive(:new).with("vsschematics_ai").and_return(queue)
    check_generation
    expect(response.parsed_body.fetch("phase")).to eq("queued")
    Discourse.cache.clear
    allow(queue).to receive(:latency).and_return(30)
    check_generation
    expect(response.parsed_body.fetch("phase")).to eq("queue_delayed")
    turn.update!(started_at: 4.minutes.ago, updated_at: 4.minutes.ago)
    check_generation
    expect(response.parsed_body.fetch("phase")).to eq("recovering")
    Discourse.cache.clear
    allow(queue).to receive(:latency).and_raise(RedisClient::ConnectionError)
    check_generation
    expect(response.parsed_body.fetch("phase")).to eq("queue_unknown")
  end

  it "uses a member's custom endpoint and leaves credentials out of stored drafts and responses" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    endpoint =
      stub_request(:post, "https://models.example.com/v1/chat/completions")
        .with(headers: { "Authorization" => "Bearer test-secret" }) do |req|
          JSON.parse(req.body).slice("model", "stream", "max_tokens") ==
            { "model" => "builder", "stream" => true, "max_tokens" => 4096 }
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
    expect(response).to have_http_status(:accepted)
    expect(worker.jobs.sole.to_json).not_to include("test-secret")
    expect(checker.jobs.sole.to_json).not_to include("test-secret")
    expect(endpoint).not_to have_been_requested
    checker.new.execute(checker.jobs.sole.fetch("args").sole.with_indifferent_access)
    perform_job
    check_generation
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

  it "reports an upstream 504 separately and restores the allowance" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    stub_request(:post, "https://models.example.com/v1/chat/completions").to_return(status: 504)
    generate_and_finish(
      options.merge(
        mode: "custom",
        custom: { endpoint: "https://models.example.com/v1", model: "test" }
      )
    )
    expect(response.parsed_body).to include(
      "status" => "failed",
      "remaining" => 3,
      "error" => I18n.t("vsschematics.ai_errors.provider_timeout")
    )
    expect(turns.sole.error_code).to eq("provider_timeout")
  end

  it "finishes a truncated simple 1.22.7 design in the same request and serves the validated draft" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    SiteSetting.vsschematics_ai_repair_attempts = 1
    endpoint = "https://models.example.com/v1/chat/completions"
    museum_request = <<~TEXT.strip
      请生成一份可下载的 .vsbp 蓝图，名称为「万物典藏馆」。我想在生存模式里亲手收集并展出当前版本的全部原版物品。请先建好主馆和第一批空展位，以后每收集满一厅，我都能接着往外扩建。

      建筑采用自然历史博物馆风格。主馆占地约 31×25 格，南面中央开门，用当地石材做基座、深色木梁做骨架，中央大厅设挑高屋顶和高窗。从入口能一眼看到中央展台，绕展台一圈后能顺路参观两侧展厅。

      两侧各设三个展区，分别用于岩石与矿物、木材与植物、作物与食物、陶器与建材、工具与装备、遗物与杂项。矿石厅用阶梯式石台，让前排不会挡住后排；木材厅留一面样品墙，方便并排比较原木和木板；小件展品使用木架，工具区预留挂架位置。每个展位都留出放铭牌的位置，展品由我亲手摆放。

      请把普通展厅做成可重复拼接的单元。东西两端各留一道 3 格宽、4 格高的扩建门，门槛与展厅地面齐平，方便以后复制展厅直接接上。主通道至少 3 格宽，每排展位都能走近。入口旁设整理台和空木箱，方便我带着新藏品回来分类。

      只使用当前游戏版本注册表里能查到的原版方块和朝向。优先保证展位可用、通道畅通、扩建接口对齐。请直接生成建筑蓝图
    TEXT
    floor = ["game:stonebricks-granite", 0, 0, 0, 30, 0, 24]
    partial = { name: "万物典藏馆", reply: "六个展区", operations: [floor] }.to_json.delete_suffix("]}")
    first = stub_request(:post, endpoint).with { |r| JSON.parse(r.body)["messages"].size == 2 }
      .to_return(body: { choices: [{ finish_reason: "length", message: { content: [
        { type: "reasoning", text: "example [1]" }, { type: "text", text: partial }, { type: "text", text: ',["game:che' }
      ] } }] }.to_json)
    last = stub_request(:post, endpoint).with { |r|
      feedback = JSON.parse(JSON.parse(r.body).fetch("messages").last.fetch("content"))
      feedback["completed_operations"] == 1 && feedback.fetch("correct_design").include?("remaining_operations")
    }.to_return(body: { choices: [{ finish_reason: "stop", message: { content: [
      { type: "text", text: '{"remaining_operations":[' }, { type: "text", text: '["game:chest-east",12,1,22]]}' }
    ] } }] }.to_json)
    params = options.merge(prompt: museum_request, detail_level: "simple",
                           mode: "custom", custom: { endpoint: endpoint, model: "builder" })
    generate_and_finish(params)
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
    turn = turns.sole
    expect(turn.plan.fetch("operations").last).to eq("block" => "game:chest-east", "from" => [12, 1, 22])
    generate(params)
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
    expect(first).to have_been_requested.once
    expect(last).to have_been_requested.once
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body.fetch("draft")).to include("name" => "万物典藏馆", "detail_level" => "simple")
    get "/schematics/ai/#{turn.id}/preview.json"
    expect(response.parsed_body.fetch("dimensions")).to eq("x" => 31, "y" => 2, "z" => 25)
    get "/schematics/ai/#{turn.id}/download"
    Zip::File.open_buffer(response.body) do |zip|
      expect(JSON.parse(zip.read("manifest.json"))).to include("gameVersion" => "1.22.7", "blockCount" => 776)
    end
  end

  it "releases the reserved credit when an output-limited response exhausts the configured repairs" do
    sign_in(user)
    SiteSetting.allow_user_locale = true
    user.update!(locale: "zh_CN")
    cutoff = DiscourseVsSchematics::AiProvider::OutputLimit.new(plan.to_json.delete_suffix("]}"))
    [0, 1].each do |retries|
      SiteSetting.vsschematics_ai_repair_attempts = retries
      expect(provider).to receive(:complete).exactly(retries + 1).times.and_raise(cutoff)
      generate_and_finish(options.merge(request_id: SecureRandom.uuid, detail_level: "simple"))
      expect(response.parsed_body).to include("status" => "failed", "remaining" => 3)
      expect(response.parsed_body.fetch("error")).to eq("模型达到单次输出上限，蓝图仍不完整。本次未扣积分。")
      expect(turns.last.validation_error).to eq("reason" => "output_limit")
    end
    expect(turns.completed).to be_empty
  end

  it "respects the streaming switch and token budget for a custom reasoning model" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    SiteSetting.vsschematics_ai_streaming = false
    SiteSetting.vsschematics_ai_max_output_tokens = 8192
    stub_request(:post, "https://models.example.com/v1/chat/completions")
      .with { |req|
        payload = JSON.parse(req.body)
        payload["max_completion_tokens"] == 8192 && !payload.key?("max_tokens") && !payload["stream"]
      }
      .to_return(status: 200, body: { choices: [{ message: { content: plan.to_json } }] }.to_json)
    generate_and_finish(
      options.merge(mode: "custom", custom: { endpoint: "https://models.example.com/v1", model: "o3-mini" })
    )
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
  end

  it "uses plain JSON if a custom endpoint explicitly rejects streaming" do
    sign_in(user)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    endpoint = "https://models.example.com/v1/chat/completions"
    streamed = stub_request(:post, endpoint).with { |r| JSON.parse(r.body)["stream"] }
      .to_return(status: 400, body: '{"error":{"message":"Streaming is not supported"}}')
    plain = stub_request(:post, endpoint).with { |r| !JSON.parse(r.body).key?("stream") }
      .to_return(status: 200, body: { choices: [{ message: { content: plan.to_json } }] }.to_json)
    generate_and_finish(options.merge(mode: "custom", custom: { endpoint: endpoint, model: "builder" }))
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
    expect(streamed).to have_been_requested.once
    expect(plain).to have_been_requested.once
  end

  it "identifies a gateway timeout reported by the community model during a revision" do
    skip "Discourse AI is optional" unless defined?(::DiscourseAi::Completions::Llm)
    sign_in(user)
    generate_and_finish
    parent_id = response.parsed_body.dig("draft", "id")
    model = Fabricate(:llm_model)
    SiteSetting.discourse_ai_enabled = true
    allow(SiteSetting).to receive(:ai_default_llm_model).and_return(model.id.to_s)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    gateway = instance_double(DiscourseAi::Completions::Llm)
    allow(DiscourseAi::Completions::Llm).to receive(:proxy).with(model).and_return(gateway)
    allow(gateway).to receive(:generate).and_raise(
      DiscourseAi::Completions::Endpoints::Base::CompletionFailed, "504 Gateway Time-out"
    )

    generate_and_finish(
      options.merge(request_id: SecureRandom.uuid, prompt: "Add a hall", parent_id: parent_id)
    )
    expect(response.parsed_body).to include(
      "error" => I18n.t("vsschematics.ai_errors.provider_timeout"),
      "remaining" => 2
    )
    get "/schematics/ai/workspace.json"
    expect(response.parsed_body.dig("generation", "prompt")).to eq("Add a hall")
    expect(response.parsed_body.dig("draft", "id")).to eq(parent_id)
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
      generate_and_finish
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
      expect(calls.sole).to include(user: user, feature_name: "vsschematics_ai")
    end
  end

  it "reads mixed text and typed deltas when Discourse AI only assembles the string deltas" do
    skip "Discourse AI is optional" unless defined?(::DiscourseAi::Completions::Llm)
    sign_in(user)
    model = Fabricate(:llm_model)
    allow(DiscourseVsSchematics::AiProvider).to receive(:community_model).and_return(model)
    allow(DiscourseVsSchematics::AiProvider).to receive(:new).and_call_original
    gateway = instance_double(DiscourseAi::Completions::Llm)
    allow(DiscourseAi::Completions::Llm).to receive(:proxy).with(model).and_return(gateway)
    SiteSetting.vsschematics_ai_repair_attempts = 0
    SiteSetting.vsschematics_ai_streaming = true
    expect(gateway).to receive(:generate).once do |*args, &on_partial|
      on_partial.call({ type: "reasoning", text: "Example: [1]" })
      on_partial.call("{")
      on_partial.call([{ type: "text", text: plan.to_json[1...-1] }])
      on_partial.call("}")
      "{}"
    end
    generate_and_finish
    expect(response.parsed_body).to include("status" => "completed", "remaining" => 2)
    expect(turns.sole.plan).to eq(plan.as_json)
  end
end
