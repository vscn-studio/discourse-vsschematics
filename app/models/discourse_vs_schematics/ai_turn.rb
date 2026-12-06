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
    scope :pending, -> { where(plan: nil, error_code: nil) }
    # Allow for up to three model calls, including slow reasoning models.
    PENDING_LIFETIME = 30.minutes
    scope :live, ->(now = Time.now.utc) { pending.where(updated_at: (now - PENDING_LIFETIME)..) }

    def self.remaining(user, now = Time.now.utc)
      active = where(user: user, created_at: now.beginning_of_day...now.tomorrow.beginning_of_day)
      used = active.merge(completed.or(live(now))).count
      [SiteSetting.vsschematics_ai_daily_limit - used, 0].max
    end

    def self.reserve(user, request_id, version, prompt, parent)
      transaction do
        ::User.lock.find(user.id)
        now = Time.now.utc
        turns = where(user: user)
        turns.where(plan: nil).where("updated_at < ?", now - 1.day).delete_all
        existing = turns.find_by(request_id: request_id)
        if existing
          unless existing.game_version == version && existing.prompt == prompt &&
                   existing.parent_id == parent&.id
            raise Conflict
          end
          existing
        else
          raise QuotaExceeded if remaining(user, now).zero?
          turn =
            turns.create!(request_id: request_id, game_version: version, prompt: prompt, parent: parent)
          yield turn if block_given?
          turn
        end
      end
    end

    def failure
      return error_code if error_code
      "expired" if plan.nil? && updated_at < Time.now.utc - PENDING_LIFETIME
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
