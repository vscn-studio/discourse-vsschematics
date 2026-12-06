# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiTurn < ActiveRecord::Base
    self.table_name = "vsschematics_ai_turns"
    belongs_to :user
    belongs_to :parent, class_name: name, optional: true

    class QuotaExceeded < StandardError
    end
    class Conflict < StandardError
    end

    scope :completed, -> { where.not(plan: nil) }
    # Recover a slot if a process died in the middle of generation.
    PENDING_LIFETIME = 15.minutes

    def self.remaining(user, now = Time.now.utc)
      active = where(user: user, created_at: now.beginning_of_day...now.tomorrow.beginning_of_day)
      used = active.where("plan IS NOT NULL OR created_at >= ?", now - PENDING_LIFETIME).count
      [SiteSetting.vsschematics_ai_daily_limit - used, 0].max
    end

    def self.reserve(user, request_id, version, prompt, parent)
      transaction do
        ::User.lock.find(user.id)
        now = Time.now.utc
        turns = where(user: user)
        turns.where(plan: nil).where("created_at < ?", now - PENDING_LIFETIME).delete_all
        existing = turns.find_by(request_id: request_id)
        if existing
          unless existing.plan && existing.game_version == version && existing.prompt == prompt &&
                   existing.parent_id == parent&.id
            raise Conflict
          end
          existing
        else
          raise QuotaExceeded if remaining(user, now).zero?
          turns.create!(
            request_id: request_id,
            game_version: version,
            prompt: prompt,
            parent: parent
          )
        end
      end
    end

    def conversation
      turns = []
      cursor = self
      while cursor && turns.length < 12
        turns << { prompt: cursor.prompt, reply: cursor.plan.fetch("reply") }
        cursor = cursor.parent
      end
      turns.reverse
    end

    def blueprint
      AiBlueprint.new(plan, GameCatalog.for(game_version))
    end
  end
end
