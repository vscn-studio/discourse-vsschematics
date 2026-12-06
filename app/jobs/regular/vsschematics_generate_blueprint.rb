# frozen_string_literal: true

module Jobs
  class VsschematicsGenerateBlueprint < ::Jobs::Base
    sidekiq_options retry: false

    def execute(args)
      turns = ::DiscourseVsSchematics::AiTurn
      turn = turns.restartable.find_by(id: args[:turn_id])
      return unless turn

      turn.with_generation_lock do
        now = Time.current
        candidate = turns.restartable(now).where(id: turn.id)
        next if candidate.update_all(started_at: now, updated_at: now).zero?
        attempt = turns.pending.where(id: turn.id, started_at: now)
        result = generate(turn, args[:custom]) do
          # Refresh the reservation before each model round, including catalog lookups.
          return if attempt.merge(turns.live).update_all(updated_at: Time.current).zero?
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
          catalog, provider, turn.prompt, turn.parent, &progress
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
    rescue ::DiscourseVsSchematics::AiBlueprint::Invalid
      { error_code: "invalid_plan" }
    rescue StandardError => e
      Rails.logger.warn("[vsschematics] Blueprint generation #{turn.id} failed (#{e.class.name})")
      { error_code: "generation_failed" }
    end
  end
end
