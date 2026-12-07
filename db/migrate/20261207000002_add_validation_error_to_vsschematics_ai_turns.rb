# frozen_string_literal: true

class AddValidationErrorToVsschematicsAiTurns < ActiveRecord::Migration[7.2]
  def change
    add_column :vsschematics_ai_turns, :validation_error, :jsonb
  end
end
