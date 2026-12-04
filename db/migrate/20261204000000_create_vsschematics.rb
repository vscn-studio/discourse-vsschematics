# frozen_string_literal: true

class CreateVsschematics < ActiveRecord::Migration[7.2]
  def change
    create_table :vsschematics_blueprints do |t|
      t.references :user, foreign_key: { on_delete: :nullify }
      t.jsonb :manifest, null: false
      t.timestamps
    end

    create_table :vsschematics_assets do |t|
      t.references :blueprint,
                   null: false,
                   index: false,
                   foreign_key: {
                     to_table: :vsschematics_blueprints,
                     on_delete: :cascade
                   }
      t.string :filename, null: false
      t.binary :content, null: false
      t.index %i[blueprint_id filename], unique: true
    end

    create_table :vsschematics_favorites do |t|
      t.references :user,
                   null: false,
                   index: false,
                   foreign_key: {
                     on_delete: :cascade
                   }
      t.references :blueprint,
                   null: false,
                   foreign_key: {
                     to_table: :vsschematics_blueprints,
                     on_delete: :cascade
                   }
      t.index %i[user_id blueprint_id], unique: true
    end
  end
end
