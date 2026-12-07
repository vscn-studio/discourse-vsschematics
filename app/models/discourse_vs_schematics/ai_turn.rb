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
    # Recovery may restart a job within this window. Each active model round renews its reservation.
    PENDING_LIFETIME = 30.minutes
    scope :live, ->(now = Time.now.utc) { pending.where(updated_at: (now - PENDING_LIFETIME)..) }
    scope :restartable,
          ->(now = Time.now.utc) { live(now).where(created_at: (now - PENDING_LIFETIME)..) }

    def self.remaining(user, now = Time.now.utc)
      active = where(user: user, created_at: now.beginning_of_day...now.tomorrow.beginning_of_day)
      used = active.merge(completed.or(live(now))).count
      [SiteSetting.vsschematics_ai_daily_limit - used, 0].max
    end

    def self.reserve(user, request_id, version, prompt, parent, detail_level: nil)
      transaction do
        ::User.lock.find(user.id)
        now = Time.now.utc
        turns = where(user: user)
        turns.where(plan: nil).where("updated_at < ?", now - 1.day).delete_all
        existing = turns.find_by(request_id: request_id)
        if existing
          unless existing.game_version == version && existing.prompt == prompt &&
                   existing.parent_id == parent&.id &&
                   (detail_level.nil? || existing.detail_level == detail_level)
            raise Conflict
          end
          existing
        else
          raise QuotaExceeded if remaining(user, now).zero?
          turn =
            turns.create!(
              request_id: request_id,
              game_version: version,
              prompt: prompt,
              parent: parent,
              detail_level:
                detail_level || parent&.detail_level || SiteSetting.vsschematics_ai_default_detail
            )
          yield turn if block_given?
          turn
        end
      end
    end

    def failure
      # Older workers persisted "expired" only when they found the plugin disabled.
      return "plugin_disabled" if error_code == "expired"
      return error_code if error_code
      return if plan || updated_at >= Time.now.utc - PENDING_LIFETIME
      started_at ? "worker_interrupted" : "queue_timeout"
    end

    # A worker can be killed during a model call. PostgreSQL releases its session lock on
    # disconnect, so a redelivered job can take over without racing a worker that is still alive.
    def with_generation_lock
      self.class.uncached do
        self.class.connection_pool.with_connection do |connection|
          key = connection.quote("vsschematics:ai-turn:#{id}")
          lock_id = "hashtextextended(#{key}, 0)"
          return unless connection.select_value("SELECT pg_try_advisory_lock(#{lock_id})")
          begin
            yield
          ensure
            connection.select_value("SELECT pg_advisory_unlock(#{lock_id})")
          end
        end
      end
    end

    def conversation(limit: 12)
      turns = []
      cursor = self
      while cursor && turns.length < limit
        turns << { prompt: cursor.prompt, reply: cursor.plan.fetch("reply") }
        break if turns.length == limit
        cursor = cursor.parent
      end
      turns.reverse
    end

    def blueprint
      AiBlueprint.new(plan, GameCatalog.for(game_version))
    end

    def preview
      key = "vsschematics:preview:v1:#{cache_key_with_version}"
      Discourse.cache.fetch(key, expires_in: 15.minutes) { blueprint.preview }
    end
  end
end
