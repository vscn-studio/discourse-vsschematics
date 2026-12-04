# frozen_string_literal: true

module ::DiscourseVsSchematics
  class Asset < ActiveRecord::Base
    self.table_name = "vsschematics_assets"
    belongs_to :blueprint
  end
end
