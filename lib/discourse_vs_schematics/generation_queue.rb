# frozen_string_literal: true

module ::DiscourseVsSchematics
  module GenerationQueue
    NAME = "vsschematics_ai"
    STATUS_AFTER = 15.seconds

    def self.start(config)
      unless config.capsules.values.any? { |capsule| capsule.queues.include?(NAME) }
        return unless config.queues.include?("default")
        concurrency = Integer(ENV.fetch("VSSCHEMATICS_AI_CONCURRENCY", "1"), exception: false)
        concurrency = 1 unless concurrency && concurrency >= 0
        return if concurrency.zero?
        config.capsule(NAME) do |capsule|
          capsule.queues = [NAME]
          capsule.concurrency = concurrency
        end
      end

      # Each site has its own pause state and OnceoffLog.
      RailsMultisite::ConnectionManagement.all_dbs.each do |db|
        ::Jobs.enqueue(:vsschematics_recover_legacy_queue, current_site_id: db)
      end
    rescue RedisClient::Error, Redis::BaseError => e
      # Discourse also schedules unfinished Onceoff jobs periodically.
      Rails.logger.warn("[vsschematics] Could not enqueue upgrade recovery at startup (#{e.class.name})")
    end

    def self.phase
      Discourse.cache.fetch("vsschematics-ai-queue-phase-v2", expires_in: STATUS_AFTER) do
        if Sidekiq.paused?
          "queue_paused"
        elsif Sidekiq::ProcessSet.new(false).none? { |p| p.queues.include?(NAME) && !p.stopping? }
          "queue_offline"
        elsif Sidekiq::Queue.new(NAME).latency >= STATUS_AFTER
          "queue_delayed"
        else
          "queued"
        end
      end
    rescue RedisClient::Error, Redis::BaseError
      "queue_unknown"
    end
  end
end
