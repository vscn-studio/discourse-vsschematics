# frozen_string_literal: true

# name: discourse-vsschematics
# about: Share Vintage Story blueprints, create buildings with AI, and explore textured 3D previews.
# version: 0.2.0
# authors: HansJack
# url: https://github.com/vscn-studio/discourse-vsschematics
# required_version: 2026.5.0

enabled_site_setting :vsschematics_enabled
add_admin_route "vsschematics.title", "discourse-vsschematics", use_new_show_route: true
register_asset "stylesheets/vsschematics.scss"
%w[
  cubes
  cube
  bookmark
  far-bookmark
  upload
  download
  link
  trash
  pencil
  check
  chevron-left
  chevron-right
  magnifying-glass
  plus
  minus
  rotate-left
  rotate-right
  expand
].each { |icon| register_svg_icon icon }

module ::DiscourseVsSchematics
  PLUGIN_NAME = "discourse-vsschematics"
end

require_relative "lib/discourse_vs_schematics/engine"

after_initialize do
  Rails.application.config.filter_parameters << :redemption_code
  reloadable_patch { SiteSetting.singleton_class.prepend(DiscourseVsSchematics::SiteSettingLabels) }

  # Discourse can fork Sidekiq from an already booted web process. Its startup hook
  # runs after CLI queue selection and before Sidekiq constructs the capsule managers.
  config = Sidekiq.default_configuration
  config.on(:startup) { DiscourseVsSchematics::GenerationQueue.start(config) }
end
