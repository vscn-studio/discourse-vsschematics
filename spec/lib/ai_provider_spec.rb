# frozen_string_literal: true

require "json"
module DiscourseVsSchematics
end
require_relative "../../lib/discourse_vs_schematics/ai_provider"

RSpec.describe DiscourseVsSchematics::AiProvider do
  def read(chunks, &on_content)
    response = double
    allow(response).to receive(:read_body) { |&block| chunks.each(&block) }
    described_class.allocate.send(:read_stream, response, &on_content)
  end

  def event(delta, finish: nil)
    packet = { choices: [{ delta: delta, finish_reason: finish }] }
    "data: #{JSON.generate(packet)}\r\n\r\n"
  end

  it "assembles UTF-8 across network boundaries and notifies once on the first content token" do
    stream = +": keepalive\r\n\r\n"
    stream << event({ reasoning_content: "planning" }) << event({ role: "assistant" })
    stream << event({ content: "林间" }) << event({ content: "小屋" }) << "data: [DONE]\r\n\r\n"
    signals = 0
    expect(read(stream.b.bytes.map(&:chr)) { signals += 1 }).to eq("林间小屋")
    expect(signals).to eq(1)
  end

  it "accepts a final choice without a DONE marker and rejects interrupted or oversized streams" do
    expect(read([event({ content: "{}" }, finish: "stop").rstrip])).to eq("{}")
    expect { read([event({ content: '{"name":' })]) }.to raise_error(described_class::Failed)
    expect { read(["data: " + "x" * described_class::MAX_BODY_BYTES]) }.to raise_error(described_class::Failed)
    expect { read(["data: {\"error\":{}}\n\n"]) }.to raise_error(described_class::Failed)
  end

  it "reads visible content parts in order and retains the last delta at the output limit" do
    first = event({ content: [
      { type: "reasoning", text: "internal" }, { type: "text", text: "万物" }
    ] })
    last = event({ content: [{ type: "text", text: "典藏馆" }] }, finish: "length")
    signals = 0
    expect { read([first, last]) { signals += 1 } }.to raise_error(described_class::OutputLimit) do |e|
      expect(e.content).to eq("万物典藏馆")
    end
    expect(signals).to eq(1)
    expect(read([first, event({ content: "典藏馆" }, finish: "stop")])).to eq("万物典藏馆")
  end
end
