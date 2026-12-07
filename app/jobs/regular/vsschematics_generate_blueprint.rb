# frozen_string_literal: true

module Jobs
  class VsschematicsGenerateBlueprint < ::Jobs::Base
    sidekiq_options queue: ::DiscourseVsSchematics::GenerationQueue::NAME, retry: false

    def execute(args)
      turns = ::DiscourseVsSchematics::AiTurn
      turn = turns.restartable.find_by(id: args[:turn_id])
      return unless turn

      turn.with_generation_lock do
        now = Time.current
        candidate = turns.restartable(now).where(id: turn.id)
        claimed = candidate.update_all(started_at: now, generation_phase: "running", updated_at: now)
        next if claimed.zero?
        attempt = turns.pending.where(id: turn.id, started_at: now)
        result = generate(turn, args[:custom]) do |phase|
          active = attempt.merge(turns.live)
          return if active.update_all(generation_phase: phase, updated_at: Time.current).zero?
        end
        attempt.merge(turns.live).update_all(result.merge(updated_at: Time.current))
      end
    end

    private

    def generate(turn, token, &progress)
      return { error_code: "plugin_disabled" } unless SiteSetting.vsschematics_enabled
      provider = ::DiscourseVsSchematics::AiProvider.for_job(turn, token)
      catalog = ::DiscourseVsSchematics::GameCatalog.for(turn.game_version)
      building =
        ::DiscourseVsSchematics::AiDesigner.generate(
          catalog, provider, turn.prompt, turn.parent,
          detail_level: turn.detail_level,
          lookup_rounds: SiteSetting.vsschematics_ai_lookup_rounds,
          repair_attempts: SiteSetting.vsschematics_ai_repair_attempts,
          &progress
        )
      { plan: building.plan }
    rescue ::DiscourseVsSchematics::AiProvider::TimedOut
      { error_code: "provider_timeout" }
    rescue ::DiscourseVsSchematics::AiProvider::Unavailable
      { error_code: "no_model" }
    rescue ::DiscourseVsSchematics::AiProvider::InvalidConfig
      { error_code: "custom_config" }
    rescue ::DiscourseVsSchematics::AiProvider::Failed
      { error_code: "provider_failed" }
    rescue ::DiscourseVsSchematics::AiBlueprint::Invalid => e
      { error_code: "invalid_plan", validation_error: e.details }
    rescue StandardError => e
      Rails.logger.warn("[vsschematics] Blueprint generation #{turn.id} failed (#{e.class.name})")
      { error_code: "generation_failed" }
    end
  end
end
