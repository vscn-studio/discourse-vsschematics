# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiBuildingsController < ::ApplicationController
    requires_plugin PLUGIN_NAME
    skip_before_action :check_xhr, only: %i[page download]
    before_action(except: :page) { response.headers["Cache-Control"] = "private, no-store" }
    before_action :ensure_logged_in, only: %i[quota generate generation preview download]

    rescue_from(AiProvider::Unavailable) { fail_request(:no_model, :service_unavailable) }
    rescue_from(AiProvider::InvalidConfig) { fail_request(:custom_config, :unprocessable_entity) }
    rescue_from(AiTurn::QuotaExceeded) { fail_request(:quota, :too_many_requests) }
    rescue_from(AiTurn::Conflict) { fail_request(:conflict, :conflict) }

    def page
      render "default/empty"
    end

    def quota
      render json: allowance
    end

    def workspace
      if current_user
        scope = AiTurn.where(user: current_user)
        scope = scope.where(game_version: game_version!) if params[:version]
        latest = scope.order(id: :desc).first
        if latest && latest.plan.nil?
          turn = latest.parent
          generation =
            generation_state(latest).merge(
              version: latest.game_version, prompt: latest.prompt, detail_level: latest.detail_level
            )
        else
          turn = latest
        end
      end
      render json: {
               versions: GameCatalog::VERSIONS,
               community_model: AiProvider.community_model&.display_name,
               default_detail: SiteSetting.vsschematics_ai_default_detail,
               **allowance,
               generation: generation,
               draft: turn && draft(turn)
             }
    end

    def generate
      version = game_version!
      prompt = params[:prompt]
      request_id = params[:request_id]
      detail = params[:detail_level]
      if !detail.nil? && !AiDesigner::DETAIL_LEVELS.key?(detail)
        return fail_request(:invalid_detail, :unprocessable_entity)
      end
      unless prompt.is_a?(String) && prompt.strip.size.between?(1, 2000) &&
               !prompt.include?("\0") && request_id.is_a?(String) &&
               /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i.match?(request_id)
        return fail_request(:invalid_input, :unprocessable_entity)
      end
      parent = owned_turns.where(game_version: version).find(params[:parent_id]) if params[
        :parent_id
      ].present?
      custom = params[:custom]
      options =
        custom.is_a?(ActionController::Parameters) ? custom.permit(:endpoint, :model, :api_key) : {}
      turn =
        AiTurn.reserve(current_user, request_id, version, prompt.strip, parent, detail_level: detail) do |reservation|
          provider = AiProvider.new(current_user, params[:mode], options)
          DB.after_commit { enqueue_generation(reservation, provider) }
        end
      render_generation(turn.reload)
    end

    def generation
      render_generation(AiTurn.where(user: current_user).find_by!(request_id: params[:request_id]))
    end

    def preview
      render json: owned_turns.find(params[:id]).preview
    end

    def download
      turn = owned_turns.find(params[:id])
      filename = turn.plan.fetch("name").gsub(%r{[[:cntrl:]\\/:*?"<>|]}, "_").strip
      send_data turn.blueprint.archive(current_user.username),
                filename: "#{filename}.vsbp",
                type: "application/octet-stream",
                disposition: "attachment"
    end

    private

    def enqueue_generation(turn, provider)
      payload = { turn_id: turn.id, custom: provider.job_token(turn) }
      begin
        check = ::Jobs::VsschematicsCheckGeneration.schedule(payload)
      rescue StandardError => e
        Rails.logger.warn(
          "[vsschematics] Could not schedule recovery for generation #{turn.id} (#{e.class.name})"
        )
      end
      ::Jobs.enqueue(:vsschematics_generate_blueprint, payload)
    rescue StandardError => e
      Rails.logger.warn("[vsschematics] Could not queue generation #{turn.id} (#{e.class.name})")
      return if check
      AiTurn.pending.where(id: turn.id, started_at: nil).update_all(
        error_code: "queue_failed",
        updated_at: Time.current
      )
    end

    def generation_state(turn)
      result = { request_id: turn.request_id }
      return result.merge(status: "completed") if turn.plan
      if (reason = turn.failure)
        return result.merge(
          status: "failed",
          error_code: reason,
          error: I18n.t("vsschematics.ai_errors.#{reason}", request_id: turn.request_id)
        )
      end
      result.merge(
        status: "pending", phase: pending_phase(turn),
        elapsed_seconds: [(Time.current - turn.created_at).to_i, 0].max
      )
    end

    def pending_phase(turn)
      recent = ::Jobs::VsschematicsCheckGeneration::INTERVAL.ago
      if turn.started_at
        if turn.updated_at >= recent || !turn.with_generation_lock { true }
          return turn.generation_phase || "running"
        end
      elsif turn.created_at >= recent
        return "queued"
      end
      phase = ::Jobs::VsschematicsCheckGeneration.queue_phase
      turn.started_at && phase == "queue_delayed" ? "recovering" : phase
    end

    def render_generation(turn)
      result = generation_state(turn).merge(remaining: AiTurn.remaining(current_user))
      result[:draft] = draft(turn) if turn.plan
      render json: result, status: request.post? && result[:status] == "pending" ? :accepted : :ok
    end

    def allowance
      {
        limit: SiteSetting.vsschematics_ai_daily_limit,
        remaining: current_user && AiTurn.remaining(current_user)
      }
    end

    def owned_turns
      AiTurn.completed.where(user: current_user)
    end

    def game_version!
      version = params[:version]
      raise Discourse::InvalidParameters unless GameCatalog::VERSIONS.include?(version)
      version
    end

    def draft(turn)
      result = {
        id: turn.id,
        version: turn.game_version,
        name: turn.plan.fetch("name"),
        detail_level: turn.detail_level,
        conversation: turn.conversation
      }
      # Older clients receive the inline preview. The workspace can request the geometry separately.
      result[:preview] = turn.preview unless params[:include_preview].to_s == "false"
      result
    end

    def fail_request(reason, status)
      render json: {
               errors: [I18n.t("vsschematics.ai_errors.#{reason}")],
               remaining: current_user && AiTurn.remaining(current_user)
             },
             status: status
    end
  end
end
