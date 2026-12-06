# frozen_string_literal: true

class CreateVsschematicsAiTurns < ActiveRecord::Migration[7.2]
  def change
    create_table :vsschematics_ai_turns do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :parent, foreign_key: { to_table: :vsschematics_ai_turns, on_delete: :nullify }
      t.uuid :request_id, null: false
      t.string :game_version, null: false
      t.text :prompt, null: false
      t.jsonb :plan
      t.timestamps
      t.index %i[user_id request_id], unique: true
      t.index %i[user_id created_at]
    end
  end
end
