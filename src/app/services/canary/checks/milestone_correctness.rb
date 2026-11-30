module Canary
  module Checks
    # Built in Slice 4 Part B. Until then it answers NotBuilt, which RunCheckJob records as status error, so the
    # manifest can name all six checks today.
    class MilestoneCorrectness < Base
    end
  end
end
