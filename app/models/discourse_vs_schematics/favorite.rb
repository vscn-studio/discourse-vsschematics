# frozen_string_literal: true

module ::DiscourseVsSchematics
  class Favorite < ActiveRecord::Base
    self.table_name = "vsschematics_favorites"
    belongs_to :blueprint
    belongs_to :user
  end
end
