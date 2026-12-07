# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Vintage Story blueprint gallery admin settings" do
  it "shows the localized enable switch and AI Builder settings in each admin locale" do
    admin = Fabricate(:admin)
    sign_in(admin)
    plugin_name = DiscourseVsSchematics::PLUGIN_NAME
    labels = {
      "en" => ["Vintage Story Blueprint Gallery", "Enable the Vintage Story Blueprint Gallery"],
      "zh_CN" => ["复古物语建筑蓝图库", "启用复古物语建筑蓝图库"],
    }

    labels.each do |locale, (title, switch)|
      SiteSetting.default_locale = locale
      get "/admin/plugins.json"
      expect(response).to have_http_status(:ok)
      plugin = response.parsed_body.fetch("plugins").find { |entry| entry["name"] == plugin_name }
      expect(plugin).to include("humanized_name" => title, "has_only_enabled_setting" => false)

      get "/admin/site_settings.json", params: { plugin: plugin_name }
      expect(response).to have_http_status(:ok)
      settings = response.parsed_body.fetch("site_settings").select { |entry| entry["plugin"] == plugin_name }
      expect(settings.map { |s| s.fetch("setting") }).to include(
        *%w[initial_credits model_id streaming request_timeout_seconds max_output_tokens lookup_rounds repair_attempts default_detail].map { |key| "vsschematics_ai_#{key}" }
      )
      expect(settings.map { |s| s.fetch("humanized_name") }.join).not_to include("translation missing")
      expect(settings.find { |s| s["setting"] == "vsschematics_enabled" }).to include(
        "setting" => "vsschematics_enabled",
        "category" => "discourse_vsschematics",
        "humanized_name" => switch,
      )
    end
  end
end
