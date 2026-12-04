# frozen_string_literal: true

module ::DiscourseVsSchematics
  class Blueprint < ActiveRecord::Base
    self.table_name = "vsschematics_blueprints"

    belongs_to :user, optional: true
    has_many :assets, class_name: "DiscourseVsSchematics::Asset"
    has_many :favorites, class_name: "DiscourseVsSchematics::Favorite"

    def manageable_by?(viewer)
      viewer.present? && (viewer.id == user_id || viewer.staff?)
    end

    def summary(viewer, favorite_count:, favorited:)
      {
        id: id,
        manifest: manifest,
        uploader: user&.username,
        created_at: created_at,
        favorite_count: favorite_count,
        favorited: favorited,
        can_edit: manageable_by?(viewer),
        can_delete: manageable_by?(viewer)
      }
    end
  end
end
