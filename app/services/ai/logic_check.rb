module Ai
  # Works out a script's maths and logic claims for itself. Ai::ScriptCheck only compares a script
  # with its research: the Penney's game script said one pattern beats another when the two are
  # exactly 50/50. It runs on scripts that argue with odds or arithmetic (needed?), with or without
  # research. Fixes are applied like ScriptCheck's.
  class LogicCheck < ScriptCheck
    KINDS = %w[wrong_maths].freeze
    MATHS = /\b(?:probabilit\w*|odds|percent\w*|chances?\s+(?:of|are)|times\s+as|
             (?:one|two|three|four|five|\d+)[-\s]+(?:times\s+)?(?:in|out\s+of)[-\s]+(?:two|three|four|five|six|eight|ten|\d+))\b|%/ix

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You check the maths and logic in the narration script of a video. The paragraphs are numbered.
      Work out every claim about numbers, odds, probability or cause and effect yourself, step by step,
      including claims made only in words ("has a better chance", "you double your chances", "this one
      is stronger"). Do not trust a claim because an earlier paragraph says it. Use symmetry and small
      cases to test comparisons.

      For each paragraph that says something false, rewrite the whole paragraph so it is true: change
      only what is wrong, keep about the same length and subject. If the point can't be made truthfully,
      replace it with a true sentence about the same subject. List only paragraphs that are wrong; list
      none when the script is right.

      Return only JSON:
      {"problems": [{"paragraph": <number>, "kind": "wrong_maths", "issue": "<what is wrong, in a few words>",
                     "fix": "<the whole paragraph, rewritten>"}]}
    PROMPT

    def self.needed?(script) = script.to_s.match?(MATHS)

    def call(script:, brief: nil)
      paragraphs = paragraphs_of(script)
      numbered = paragraphs.each_with_index.map { |paragraph, index| "[#{index + 1}] #{paragraph}" }.join("\n\n")
      result = @generator.call(instructions: SYSTEM_PROMPT, input: "Topic: #{brief}\n\nScript:\n#{numbered}", effort: "medium")
      fixes = fixes_from(result.text, paragraphs)
      fixes.each { |fix| paragraphs[fix["paragraph"] - 1] = fix["after"] }
      Result.new(text: paragraphs.join("\n\n"), fixes: fixes, total_tokens: result.total_tokens, cost_usd: result.cost_usd)
    end
  end
end
