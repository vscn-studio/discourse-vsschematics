# frozen_string_literal: true

# name: discourse-vsschematics
# about: Share Vintage Story blueprints, create buildings with AI, and explore textured 3D previews.
# version: 0.2.0
# authors: HansJack
# url: https://github.com/vscn-studio/discourse-vsschematics
# required_version: 2026.5.0

enabled_site_setting :vsschematics_enabled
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
  reloadable_patch { SiteSetting.singleton_class.prepend(DiscourseVsSchematics::SiteSettingLabels) }
end
