# The stored Kit connection (AS section 4, CON-days-since-001 section 1.2). Both tokens are encrypted at rest with
# Active Record encryption (I-08): non-deterministic, and plain text in the column is an error. A model never calls a
# service, so the refreshing lives in the token manager service, which only reads and writes this class.
class KitConnection < KitRecord
  STATUSES = %w[active lost].freeze

  encrypts :access_token, :refresh_token

  # Keeps both tokens out of #inspect and out of the logged attributes, besides the :token filter.
  self.filter_attributes += [ :access_token, :refresh_token ]

  validates :status, inclusion: { in: STATUSES }
  validates :kit_account_id, presence: true, uniqueness: true
  validates :expires_at, presence: true
  validates :baseline_total, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # The connection the app uses: the active row, else the row touched last (so /admin can say "lost"), else nil.
  def self.current
    find_by(status: "active") || order(updated_at: :desc, id: :desc).first
  end

  def lost? = status == "lost"
end
