# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiCreditAccount < ActiveRecord::Base
    self.table_name = "vsschematics_ai_credit_accounts"
    belongs_to :user

    def self.for_user(user)
      find_by(user_id: user.id) || transaction do
        ::User.lock.find(user.id)
        find_or_create_by!(user_id: user.id) do |account|
          account.granted = SiteSetting.vsschematics_ai_initial_credits
        end
      end
    end

    def remaining(now = Time.current)
      used = AiTurn.where(credit_account_id: id).merge(AiTurn.completed.or(AiTurn.live(now))).count
      [granted - used, 0].max
    end
  end
end
