# frozen_string_literal: true

DiscourseVsSchematics::Engine.routes.draw do
  get "/" => "blueprints#page"
  get "/catalog" => "blueprints#index"
  post "/publish" => "blueprints#create"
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
end
