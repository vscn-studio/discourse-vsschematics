# frozen_string_literal: true

require "rails_helper"
require "sidekiq/capsule"

RSpec.describe DiscourseVsSchematics::GenerationQueue do
  let(:config) { Sidekiq::Config.new }
  let(:queue) { described_class::NAME }

  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("VSSCHEMATICS_AI_CONCURRENCY", "1").and_return("1")
    allow(RailsMultisite::ConnectionManagement).to receive(:all_dbs).and_return(%w[default other])
    allow(Jobs).to receive(:enqueue)
  end

  it "reserves independent capacity and schedules upgrade recovery for each site" do
    config.queues = %w[critical,8 default,4 low,2]
    config.concurrency = 5
    described_class.start(config)
    expect(config.capsule(queue).queues).to eq([queue])
    expect(config.capsule(queue).concurrency).to eq(1)
    expect(config.total_concurrency).to eq(6)
    expect(config.default_capsule.weights).to eq("critical" => 8, "default" => 4, "low" => 2)
    %w[default other].each do |site|
      expect(Jobs).to have_received(:enqueue).with(:vsschematics_recover_legacy_queue, current_site_id: site)
    end
  end

  it "respects an explicit consumer, specialized processes and the per-process override" do
    config.queues = %w[critical]
    described_class.start(config)
    expect(config.capsules.keys).to eq(["default"])

    config.queues = %w[default]
    allow(ENV).to receive(:fetch).with("VSSCHEMATICS_AI_CONCURRENCY", "1").and_return("0")
    described_class.start(config)
    expect(config.capsules.keys).to eq(["default"])
    expect(Jobs).not_to have_received(:enqueue)

    allow(ENV).to receive(:fetch).with("VSSCHEMATICS_AI_CONCURRENCY", "1").and_return("2")
    described_class.start(config)
    expect(config.capsule(queue).concurrency).to eq(2)
    config.capsule(queue).concurrency = 3
    described_class.start(config)
    expect(config.capsule(queue).concurrency).to eq(3)
  end

  it "keeps the worker available when the startup recovery enqueue fails" do
    config.queues = %w[default]
    allow(Jobs).to receive(:enqueue).and_raise(RedisClient::ConnectionError)
    described_class.start(config)
    expect(config.capsule(queue).queues).to eq([queue])
  end
end
