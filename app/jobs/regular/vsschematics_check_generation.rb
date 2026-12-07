# frozen_string_literal: true

module Jobs
  class VsschematicsCheckGeneration < ::Jobs::Base
    sidekiq_options queue: ::DiscourseVsSchematics::GenerationQueue::NAME

    INTERVAL = 2.minutes

    def self.schedule(payload)
      # Immediate jobs also execute delayed jobs inline in development and tests.
      ::Jobs.enqueue_in(INTERVAL, :vsschematics_check_generation, payload.dup) if ::Jobs.run_later?
    end

    def execute(args)
      turn = ::DiscourseVsSchematics::AiTurn.restartable.find_by(id: args[:turn_id])
      return unless turn

      # Keep the next check in Redis before handing the work back to a model worker.
      # It survives a hard kill after Sidekiq has already removed the job from the queue.
      payload = args.slice(:turn_id, :custom)
      next_check = self.class.schedule(payload)
      # Release the lock before enqueueing, as another worker can pick up the job immediately.
      return unless turn.with_generation_lock { true }
      Rails.logger.info("[vsschematics] Redelivering generation #{turn.id} (#{turn.request_id})")
      ::Jobs.enqueue(:vsschematics_generate_blueprint, payload)
    rescue StandardError => e
      # Let Sidekiq retry a failed scheduling operation. Once a successor exists it owns
      # the next retry, including when Redis loses the reply to an immediate enqueue.
      raise unless next_check
      Rails.logger.warn("[vsschematics] Could not redeliver generation #{turn.id} (#{e.class.name})")
    end
  end
end
