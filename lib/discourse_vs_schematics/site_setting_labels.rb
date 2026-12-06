# frozen_string_literal: true

module ::DiscourseVsSchematics
  module SiteSettingLabels
    def humanized_names(name)
      case name.to_s
      when "vsschematics_enabled" then I18n.t("vsschematics.enable_gallery")
      when "vsschematics_ai_daily_limit" then I18n.t("vsschematics.ai_daily_limit")
      when "vsschematics_ai_model_id" then I18n.t("vsschematics.ai_model_id")
      else super
      end
    end
  end
end
