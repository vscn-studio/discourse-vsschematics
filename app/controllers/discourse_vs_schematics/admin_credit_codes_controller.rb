# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AdminCreditCodesController < ::Admin::AdminController
    requires_plugin PLUGIN_NAME
    skip_before_action :check_xhr, only: :index, if: -> { request.format.html? }
    before_action { response.headers["Cache-Control"] = "private, no-store" }

    PAGE_SIZE = 50

    def index
      return render "default/empty" if request.format.html?
      history = AiCreditCode.redeemed
      if params[:before_time].present? || params[:before_id].present?
        timestamp = Time.iso8601(params[:before_time].to_s)
        id = Integer(params[:before_id].to_s, 10)
        history = history.where("(redeemed_at, id) < (?, ?)", timestamp, id)
      end
      records = history.limit(PAGE_SIZE + 1).to_a
      render json: {
               available: AiCreditCode.where(redeemed_at: nil).count,
               has_more: records.size > PAGE_SIZE,
               redemptions: records.first(PAGE_SIZE).map do |code|
                 {
                   id: code.id, code: code.code, points: code.points,
                   user_id: code.user_id, username: code.redeemed_username,
                   redeemed_at: code.redeemed_at.iso8601(6)
                 }
               end
             }
    rescue ArgumentError
      raise Discourse::InvalidParameters
    end

    def create
      result = AiCreditCode.issue!(params[:redemption_codes], params.fetch(:points, 1))
      render json: result.merge(available: AiCreditCode.where(redeemed_at: nil).count)
    rescue AiCreditCode::InvalidBatch
      render json: { errors: [I18n.t("vsschematics.ai_errors.invalid_code_batch")] },
             status: :unprocessable_entity
    end
  end
end
