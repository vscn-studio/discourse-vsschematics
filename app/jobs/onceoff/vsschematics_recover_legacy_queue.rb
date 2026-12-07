# frozen_string_literal: true

module Jobs
  class VsschematicsRecoverLegacyQueue < ::Jobs::Onceoff
    sidekiq_options queue: ::DiscourseVsSchematics::GenerationQueue::NAME, retry: true

    LEGACY_CLASSES = %w[Jobs::VsschematicsGenerateBlueprint Jobs::VsschematicsCheckGeneration].freeze

    def execute_onceoff(_args)
      waiting = ::DiscourseVsSchematics::AiTurn.restartable.pluck(:id).to_set
      return if waiting.empty?

      site = RailsMultisite::ConnectionManagement.current_db
      # Old custom-provider tokens exist only in Sidekiq. Check the delayed watchdogs
      # first, then the ready queue for checks already promoted before the upgrade.
      sources = [Sidekiq::ScheduledSet.new.scan("Jobs::Vsschematics"), Sidekiq::Queue.new("default")]
      sources.each do |jobs|
        jobs.each do |job|
          next unless job.queue == "default" && LEGACY_CLASSES.include?(job.klass)
          payload = job.args.first
          next unless payload["current_site_id"] == site && waiting.delete?(payload["turn_id"])
          ::Jobs.enqueue(:vsschematics_check_generation, payload.slice("turn_id", "custom").symbolize_keys)
          return if waiting.empty?
        end
      end
    end
  end
end
