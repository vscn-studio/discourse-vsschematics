# frozen_string_literal: true

module Jobs
  class VsschematicsGenerateBlueprint < ::Jobs::Base
    sidekiq_options retry: false

    def execute(args)
      turns = ::DiscourseVsSchematics::AiTurn
      turn = turns.find_by(id: args[:turn_id])
      return unless turn

      now = Time.current
      claimed = turns.live(now).where(id: turn.id, started_at: nil)
      return if claimed.update_all(started_at: now, updated_at: now).zero?

      result = generate(turn, args[:custom])
      turns.live.where(id: turn.id).update_all(result.merge(updated_at: Time.current))
    end

    private

    def generate(turn, token)
      return { error_code: "expired" } unless SiteSetting.vsschematics_enabled
      provider = ::DiscourseVsSchematics::AiProvider.for_job(turn, token)
      catalog = ::DiscourseVsSchematics::GameCatalog.for(turn.game_version)
      building =
        ::DiscourseVsSchematics::AiDesigner.generate(catalog, provider, turn.prompt, turn.parent)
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
