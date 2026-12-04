# frozen_string_literal: true

module ::DiscourseVsSchematics
  class Engine < ::Rails::Engine
    engine_name PLUGIN_NAME
    isolate_namespace DiscourseVsSchematics
    config.autoload_paths << File.join(config.root, "lib")
  end
end
