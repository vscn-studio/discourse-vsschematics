# frozen_string_literal: true

class CreateVsschematicsAiCredits < ActiveRecord::Migration[7.2]
  def change
    create_table :vsschematics_ai_credit_accounts do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.bigint :granted, null: false
      t.check_constraint "granted >= 0", name: "vss_ai_granted_nonnegative"
    end

    # Turns created under the daily allowance keep a NULL account and cost no new credits.
    add_reference :vsschematics_ai_turns, :credit_account, index: { where: "credit_account_id IS NOT NULL" },
                  foreign_key: { to_table: :vsschematics_ai_credit_accounts, on_delete: :cascade }

    create_table :vsschematics_ai_credit_codes do |t|
      t.string :code, null: false, limit: 128
      t.integer :points, null: false
      t.references :user, index: false, foreign_key: { on_delete: :nullify }
      t.string :redeemed_username
      t.datetime :redeemed_at
      t.index :code, unique: true
      t.index %i[redeemed_at id], where: "redeemed_at IS NOT NULL"
      t.check_constraint "points > 0", name: "vss_ai_code_points_positive"
    end
  end
end
