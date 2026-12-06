# frozen_string_literal: true

class TrackVsschematicsAiGeneration < ActiveRecord::Migration[7.2]
  def change
    change_table :vsschematics_ai_turns, bulk: true do |t|
      t.datetime :started_at
      t.string :error_code
    end
  end
end
