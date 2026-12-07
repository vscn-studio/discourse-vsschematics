# frozen_string_literal: true

module ::DiscourseVsSchematics
  module SiteSettingLabels
    def humanized_names(name)
      case name.to_s
      when "vsschematics_enabled" then I18n.t("vsschematics.enable_gallery")
      when /\Avsschematics_ai_/ then I18n.t("vsschematics.#{name.to_s.delete_prefix("vsschematics_")}")
      else super
      end
    end
  end
end
