# frozen_string_literal: true

DiscourseVsSchematics::Engine.routes.draw do
  get "/" => "blueprints#page"
  get "/catalog" => "blueprints#index"
  post "/publish" => "blueprints#create"
  get "/ai" => "ai_buildings#page"
  get "/ai/workspace" => "ai_buildings#workspace"
  get "/ai/quota" => "ai_buildings#quota"
  post "/ai/redeem" => "ai_buildings#redeem"
  post "/ai/generate" => "ai_buildings#generate"
  get "/ai/requests/:request_id" => "ai_buildings#generation",
      constraints: { request_id: /[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}/ }
  get "/ai/:id/download" => "ai_buildings#download", constraints: { id: /\d+/ }
  get "/ai/:id/preview" => "ai_buildings#preview", constraints: { id: /\d+/ }
  scope "/:id", constraints: { id: /\d+/ } do
    get "/" => "blueprints#page"
    get "/details" => "blueprints#show"
    patch "/" => "blueprints#update"
    delete "/" => "blueprints#destroy"
    put "/favorite" => "blueprints#favorite"
    delete "/favorite" => "blueprints#unfavorite"
    get "/download" => "blueprints#download"
    get "/assets/:filename" => "blueprints#asset",
        :constraints => {
          filename: /preview\.(?:mesh|json)|atlas-\d+\.png/
        },
        :format => false
  end
end

Discourse::Application.routes.draw do
  mount ::DiscourseVsSchematics::Engine, at: "/schematics"

  scope "/admin/plugins/discourse-vsschematics", constraints: AdminConstraint.new do
    get "/credit-codes" => "discourse_vs_schematics/admin_credit_codes#index"
    post "/credit-codes" => "discourse_vs_schematics/admin_credit_codes#create"
  end
end
