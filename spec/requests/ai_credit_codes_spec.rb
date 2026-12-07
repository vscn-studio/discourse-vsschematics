# frozen_string_literal: true

require "rails_helper"

RSpec.describe "AI Builder credits and redemption codes" do
  let(:admin) { Fabricate(:admin) }
  let(:member) { Fabricate(:user) }
  let(:codes) { DiscourseVsSchematics::AiCreditCode }
  let(:admin_path) { "/admin/plugins/discourse-vsschematics/credit-codes.json" }

  def redeem(value)
    post "/schematics/ai/redeem.json", params: { redemption_code: value }
  end

  it "issues case-sensitive single-use codes, preserves their value and records who used them" do
    sign_in(admin)
    post admin_path, params: { redemption_codes: " Oak \r\n\nOak\noak", points: 4 }
    expect(response.parsed_body).to include("added" => 2, "skipped" => 1, "available" => 2)
    post admin_path, params: { redemption_codes: "new\n" + "a" * 129, points: 1 }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(codes.count).to eq(2)

    sign_in(member)
    redeem(" Oak ")
    expect(response.parsed_body).to include("remaining" => 7, "points" => 4)
    used_at = codes.find_by!(code: "Oak").redeemed_at.iso8601(6)
    redeem("Oak")
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body).to include("remaining" => 7)
    get "/schematics/ai/workspace.json"
    expect(response.body).not_to include("Oak")

    sign_in(admin)
    post admin_path, params: { redemption_codes: "Oak", points: 9 }
    expect(response.parsed_body).to include("added" => 0, "skipped" => 1)
    redeem("Oak")
    expect(response.parsed_body).to include("remaining" => 3)
    get admin_path
    expect(response.parsed_body.fetch("redemptions").sole).to include(
      "code" => "Oak", "user_id" => member.id, "username" => member.username,
      "points" => 4, "redeemed_at" => used_at
    )
    expect(response.parsed_body.fetch("available")).to eq(1)
  end

  it "retains a member's original grant and exempts turns submitted before migration" do
    site_default = SiteSetting.vsschematics_ai_initial_credits
    DiscourseVsSchematics::AiTurn.create!(
      user: member, game_version: "1.22.7", request_id: SecureRandom.uuid,
      prompt: "old draft", plan: { name: "old", reply: "done", operations: [] }
    )
    sign_in(member)
    get "/schematics/ai/quota.json"
    expect(response.parsed_body.fetch("remaining")).to eq(site_default)
    SiteSetting.vsschematics_ai_initial_credits = 0
    get "/schematics/ai/quota.json"
    expect(response.parsed_body.fetch("remaining")).to eq(site_default)
    sign_in(admin)
    get "/schematics/ai/quota.json"
    expect(response.parsed_body.fetch("remaining")).to eq(0)
    post admin_path, params: { redemption_codes: "ONE" }
    redeem("ONE")
    expect(response.parsed_body).to include("remaining" => 1, "points" => 1)
  end

  it "requires sign-in for redemption and restricts issuing codes and reading history to admins" do
    redeem("ONE")
    expect(response).to have_http_status(:forbidden)
    [member, Fabricate(:moderator)].each do |other|
      sign_in(other)
      get admin_path
      expect(response.status).to be_in([403, 404])
      post admin_path, params: { redemption_codes: "ONE" }
      expect(response.status).to be_in([403, 404])
    end
    expect(codes.count).to eq(0)
  end

  it "pages through tied timestamps and keeps used codes after account deletion" do
    sign_in(admin)
    stub_const(DiscourseVsSchematics::AdminCreditCodesController, :PAGE_SIZE, 1) do
      codes.issue!("older\nnewer", 2)
      freeze_time do
        codes.redeem!(member, "older")
        codes.redeem!(member, "newer")
      end
      username = member.username
      member.delete
      get admin_path
      first = response.parsed_body.fetch("redemptions").sole
      expect(first).to include("username" => username, "user_id" => nil)
      expect(response.parsed_body.fetch("has_more")).to be(true)
      get admin_path, params: { before_id: first.fetch("id"), before_time: first.fetch("redeemed_at") }
      last = response.parsed_body.fetch("redemptions").sole
      expect([first["code"], last["code"]]).to match_array(%w[older newer])
      expect(response.parsed_body.fetch("has_more")).to be(false)
      redeem(first.fetch("code"))
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
