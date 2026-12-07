# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiCreditCode < ActiveRecord::Base
    self.table_name = "vsschematics_ai_credit_codes"
    belongs_to :user, optional: true

    class InvalidBatch < StandardError
    end
    class Unavailable < StandardError
    end

    scope :redeemed, -> { where.not(redeemed_at: nil).order(redeemed_at: :desc, id: :desc) }

    def self.issue!(text, points)
      unless text.is_a?(String) && points.to_s.match?(/\A\d{1,10}\z/) &&
               points.to_i.between?(1, 2_147_483_647)
        raise InvalidBatch
      end
      lines = text.lines.map(&:strip).reject(&:empty?)
      raise InvalidBatch if lines.empty? || !lines.all? { |code| valid_code?(code) }

      rows = lines.uniq.sort.map { |code| { code: code, points: points.to_i } }
      added = insert_all(rows, unique_by: :code, returning: %w[id]).rows.size
      { added: added, skipped: lines.size - added }
    end

    def self.redeem!(user, text)
      code = text.strip if text.is_a?(String)
      raise Unavailable unless valid_code?(code)

      transaction do
        # Reservations and redemptions acquire the user lock in the same order.
        member = ::User.lock.find(user.id)
        voucher = lock.find_by(code: code, redeemed_at: nil)
        raise Unavailable unless voucher
        account = AiCreditAccount.for_user(member)
        account.update!(granted: account.granted + voucher.points)
        voucher.update!(user_id: member.id, redeemed_username: member.username, redeemed_at: Time.current)
        voucher
      end
    end

    def self.valid_code?(code)
      code.is_a?(String) && code.size.between?(1, 128) && !code.match?(/[[:cntrl:]]/)
    end
    private_class_method :valid_code?
  end
end
