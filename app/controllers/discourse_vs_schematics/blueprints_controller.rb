# frozen_string_literal: true

module ::DiscourseVsSchematics
  class BlueprintsController < ::ApplicationController
    requires_plugin PLUGIN_NAME
    skip_before_action :check_xhr, only: %i[page download asset]
    before_action :ensure_logged_in,
                  only: %i[create update destroy favorite unfavorite]
    before_action :ensure_can_manage, only: %i[update destroy]
    rescue_from ExportPackage::Invalid do |error|
      render json: {
               errors: [
                 I18n.t(
                   "vsschematics.errors.#{error.reason}",
                   file: error.filename
                 )
               ]
             },
             status: :unprocessable_entity
    end

    PAGE_SIZE = 18

    def page
      blueprint if params[:id]
      render "default/empty"
    end

    def index
      scope = Blueprint.all
      if params[:favorites] == "true"
        ensure_logged_in
        scope =
          scope.where(
            id: Favorite.where(user_id: current_user.id).select(:blueprint_id)
          )
      end
      if (query = params[:q].to_s.strip.first(200)).present?
        pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
        scope =
          scope.where(
            "manifest->>'name' ILIKE :q OR manifest->>'author' ILIKE :q",
            q: pattern
          )
      end
      total = scope.count
      pages = [(total + PAGE_SIZE - 1) / PAGE_SIZE, 1].max
      page_number = params[:page].to_i.clamp(1, pages)
      items =
        scope
          .includes(:user)
          .order(id: :desc)
          .limit(PAGE_SIZE)
          .offset((page_number - 1) * PAGE_SIZE)
          .to_a
      favorites = Favorite.where(blueprint_id: items.map(&:id))
      counts = favorites.group(:blueprint_id).count
      mine =
        (
          if current_user
            favorites
              .where(user_id: current_user.id)
              .pluck(:blueprint_id)
              .to_set
          else
            Set.new
          end
        )
      render json: {
               items:
                 items.map { |item|
                   item.summary(
                     current_user,
                     favorite_count: counts.fetch(item.id, 0),
                     favorited: mine.include?(item.id)
                   )
                 },
               total: total,
               page: page_number,
               pages: pages
             }
    end

    def show
      render json: blueprint.summary(current_user, **favorite_state)
    end

    def create
      RateLimiter.new(
        current_user,
        "vsschematics-publish",
        10,
        10.minutes
      ).performed!
      package = ExportPackage.new(params[:files])
      manifest = package.manifest
      manifest = manifest.merge(editable_details) if params.key?(:details)
      record =
        Blueprint.transaction do
          item = Blueprint.create!(user: current_user, manifest: manifest)
          package.files.each do |name, file|
            item.assets.create!(
              filename: name,
              content: File.binread(file.path)
            )
          end
          item
        end
      render json: { id: record.id }, status: :created
    end

    def update
      details = editable_details
      blueprint.with_lock do
        blueprint.update!(manifest: blueprint.manifest.merge(details))
      end
      head :no_content
    end

    def destroy
      blueprint.destroy!
      head :no_content
    end

    def favorite
      blueprint.favorites.find_or_create_by!(user: current_user)
      render json: favorite_state
    end

    def unfavorite
      blueprint.favorites.where(user: current_user).delete_all
      render json: favorite_state
    end

    def download
      serve_file(
        blueprint.manifest.fetch("blueprintFile"),
        "application/octet-stream",
        "attachment"
      )
    end

    def asset
      filename = params.fetch(:filename)
      type = {
        ".mesh" => "application/octet-stream",
        ".png" => "image/png",
        ".json" => "application/json"
      }
      serve_file(filename, type.fetch(File.extname(filename)), "inline")
    end

    private

    def ensure_can_manage
      unless blueprint.manageable_by?(current_user)
        raise Discourse::InvalidAccess
      end
    end

    def editable_details
      input = params[:details]
      details = input.slice(:name, :author, :description) if input.is_a?(
        ActionController::Parameters
      )
      unless details.present? &&
               details.values.all? { |value| valid_detail_text?(value) } &&
               (!details.key?(:name) || details[:name].present?)
        raise Discourse::InvalidParameters,
              I18n.t("vsschematics.errors.details")
      end
      details.permit(:name, :author, :description).to_h
    end

    def valid_detail_text?(value)
      value.is_a?(String) && value.valid_encoding? && !value.include?("\0") &&
        value.bytesize <= 512.kilobytes
    end

    def blueprint
      @blueprint ||= Blueprint.find(params[:id])
    end

    def favorite_state
      {
        favorite_count: blueprint.favorites.count,
        favorited:
          !!current_user && blueprint.favorites.exists?(user: current_user)
      }
    end

    def serve_file(name, type, disposition)
      asset = blueprint.assets.select(:id, :filename).find_by!(filename: name)
      expires_in 1.hour, public: false
      return unless stale?(etag: [blueprint, asset.id], public: false)
      response.headers["X-Content-Type-Options"] = "nosniff"
      send_data Asset.where(id: asset.id).pick(:content),
                filename: name,
                type: type,
                disposition: disposition
    end
  end
end
