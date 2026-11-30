# A generator of incident histories, for property specs (AC-050 now; Slice 5 reuses it for the counter table).
# It only makes data: a list of steps. What the steps should do is predicted by a reference model in the spec
# that uses it, and that model shares no code with the recorder.
#
#   steps = IncidentHistories.generate(Random.new(1))
#   steps.first  # => { check_id: "token_health", op: :fail, minutes: 37, cause: nil }
#
# op is :pass, :fail, :error or :classify. For :classify, cause is "kit", "ours" or "infra" and which incident
# gets it is chosen by the spec from the incidents that exist (pick is a number in 0...1 to index with).
module IncidentHistories
  CHECK_IDS = %w[contract_drift token_health rate_budget].freeze
  OPS = %i[pass fail error classify].freeze
  CAUSES = %w[kit ours infra].freeze

  def self.generate(rng, max_steps: 40)
    ids = CHECK_IDS.sample(rng.rand(1..3), random: rng)
    Array.new(rng.rand(1..max_steps)) do
      op = OPS.sample(random: rng)
      step = { check_id: ids.sample(random: rng), op: op, minutes: rng.rand(1..1440), cause: nil, pick: rng.rand }
      step[:cause] = CAUSES.sample(random: rng) if op == :classify
      step
    end
  end
end
