# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiBuildingsController < ::ApplicationController
    requires_plugin PLUGIN_NAME
    skip_before_action :check_xhr, only: %i[page download]
    before_action(except: :page) { response.headers["Cache-Control"] = "private, no-store" }
    before_action :ensure_logged_in, only: %i[quota generate download]

    rescue_from(AiProvider::Unavailable) { fail_request(:no_model, :service_unavailable) }
    rescue_from(AiProvider::InvalidConfig) { fail_request(:custom_config, :unprocessable_entity) }
    rescue_from(AiProvider::Failed) { fail_request(:provider_failed, :bad_gateway) }
    rescue_from(AiBlueprint::Invalid) { fail_request(:invalid_plan, :unprocessable_entity) }
    rescue_from(AiTurn::QuotaExceeded) { fail_request(:quota, :too_many_requests) }
    rescue_from(AiTurn::Conflict) { fail_request(:conflict, :conflict) }

    def page
      render "default/empty"
    end

    def quota
      render json: allowance
    end

    def workspace
      turn =
        if current_user
          scope = AiTurn.completed.where(user: current_user)
          scope = scope.where(game_version: game_version!) if params[:version]
          scope.order(id: :desc).first
        end
      render json: {
               versions: GameCatalog::VERSIONS,
               community_model: AiProvider.community_model&.display_name,
               **allowance,
               draft: turn && draft(turn, turn.blueprint)
             }
    end

    def generate
      version = game_version!
      prompt = params[:prompt]
      request_id = params[:request_id]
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
      mode = params[:mode]
      hijack do
        turn = AiTurn.reserve(current_user, request_id, version, prompt.strip, parent)
        building = turn.plan ? turn.blueprint : generate_draft(turn, mode, options)
        render json: { remaining: AiTurn.remaining(current_user), draft: draft(turn, building) }
      rescue StandardError => error
        # Discourse's deferred HTTP response runs outside ActionController's rescue wrapper.
        raise unless rescue_with_handler(error)
      end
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

    def generate_draft(turn, mode, options)
      provider = AiProvider.new(current_user, mode, options)
      building =
        AiDesigner.generate(GameCatalog.for(turn.game_version), provider, turn.prompt, turn.parent)
      # A worker whose reservation already expired must not resurrect it.
      saved =
        AiTurn.where(id: turn.id, plan: nil).update_all(
          plan: building.plan,
          updated_at: Time.current
        )
      raise AiTurn::Conflict if saved != 1
      turn.plan = building.plan
      building
    ensure
      AiTurn.where(id: turn.id, plan: nil).delete_all unless turn.plan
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

    def draft(turn, building)
      {
        id: turn.id,
        version: turn.game_version,
        name: turn.plan.fetch("name"),
        conversation: turn.conversation,
        preview: building.preview
      }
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
