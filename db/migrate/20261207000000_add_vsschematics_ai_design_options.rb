# frozen_string_literal: true

class AddVsschematicsAiDesignOptions < ActiveRecord::Migration[7.2]
  def change
    change_table :vsschematics_ai_turns, bulk: true do |t|
      t.string :detail_level, null: false, default: "balanced"
      t.string :generation_phase
    end
  end
end
