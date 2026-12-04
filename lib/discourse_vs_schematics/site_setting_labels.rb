# frozen_string_literal: true

module ::DiscourseVsSchematics
  module SiteSettingLabels
    def humanized_names(name)
      return super unless name.to_s == "vsschematics_enabled"
      I18n.t("vsschematics.enable_gallery")
    end
  end
end
