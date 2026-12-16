module Ai
  # Checks a script written from research against that research, paragraph by paragraph, and fixes
  # what it finds: a detail the research doesn't give, an uncertain one said as plain fact, two people
  # (or an actor and the role they played) mixed up, or a mystery the research doesn't raise. The
  # writer is told all of this already and still slipped: project 58's script said Nichelle Nichols
  # planned to leave "after season one" (marked unconfirmed), asked "what did King say to Uhura?" (he
  # spoke to Nichols, who played her) and closed on a mystery the research didn't have. One gpt-5-mini
  # call, a few tenths of a cent. Only the paragraphs it fixes change; the rest stays word for word.
  class ScriptCheck
    # text: the script with the fixes applied. fixes: [{ "paragraph", "kind", "issue", "before", "after" }].
    Result = Data.define(:text, :fixes, :total_tokens, :cost_usd)

    KINDS = %w[not_in_research uncertain_as_fact mixed_up invented_mystery].freeze
    # A fix may grow its paragraph a little ("Nichols later said ..."), not turn it into a new one.
    MAX_GROWTH = 1.5
    MAX_FACTS = 40
    # Words a fix may not bring in: project 2's narration said "by that deduction" six times and cited
    # Wikipedia three times, all added by the check.
    SOURCE_TALK = /\bwikipedia\b|\bdeduction\b/i

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You fact-check the narration script of a documentary video against its research. The paragraphs
      are numbered. Find each paragraph with one of these problems:
      - not_in_research: a name, date, age, number, place, quote or event that the research facts
        don't give. Plain background anyone knows ("Star Trek is a TV series") is fine.
      - uncertain_as_fact: something the research lists as uncertain or not confirmed, said as plain
        fact. Fix it by attributing it ("she later said", "reportedly") or leaving that detail out.
      - mixed_up: two people confused, or an actor and the role they played ("King spoke to Uhura"
        when he spoke to Nichelle Nichols, who played her).
      - invented_mystery: a mystery, open question or doubt that the research doesn't raise.

      Maths is not a research claim: never flag a calculation, a worked example, a rule of a game or a
      step of reasoning for not being in the research. Never add the name of a source ("according to
      Wikipedia") or talk about how you know something ("by that deduction") to the narration.

      For each one, rewrite the whole paragraph so it is right: change only what is wrong, keep every
      other word, keep about the same length and the same subject. Never add a fact the research
      doesn't give. If the detail can't be fixed, leave it out. List only paragraphs with a problem;
      list none when the script is right.

      Return only JSON:
      {"problems": [{"paragraph": <number>, "kind": "#{KINDS.join('" | "')}",
                     "issue": "<what is wrong, in a few words>", "fix": "<the whole paragraph, rewritten>"}]}
    PROMPT

    def initialize(generator: Ai::ResearchGenerator.new(model: ENV.fetch("OPENAI_SCRIPT_CHECK_MODEL", "gpt-6.1-terra")))
      @generator = generator
    end

    # research: the project's stored research ("facts", "uncertain", "story_check").
    def call(script:, research:)
      paragraphs = paragraphs_of(script)
      result = @generator.call(instructions: SYSTEM_PROMPT, input: input_for(paragraphs, research), effort: "low")
      fixes = fixes_from(result.text, paragraphs)
      fixes.each { |fix| paragraphs[fix["paragraph"] - 1] = fix["after"] }
      Result.new(text: paragraphs.join("\n\n"), fixes: fixes, total_tokens: result.total_tokens, cost_usd: result.cost_usd)
    end

    private
      def paragraphs_of(text)
        text.to_s.split(/\n\s*\n/).map(&:strip).reject(&:empty?)
      end

      def input_for(paragraphs, research)
        facts = Array(research["facts"]).first(MAX_FACTS).map { |fact| "- #{fact}" }
        uncertain = Array(research["uncertain"]).map { |item| "- #{item}" }
        check = research["story_check"]
        [ "Research facts:\n#{facts.join("\n")}",
          ("Uncertain or not confirmed:\n#{uncertain.join("\n")}" if uncertain.any?),
          ("The story itself: #{check["status"]}. #{check["note"]}".strip if check.is_a?(Hash) && check["status"].present?),
          "Script:\n#{paragraphs.each_with_index.map { |paragraph, index| "[#{index + 1}] #{paragraph}" }.join("\n\n")}" ].compact.join("\n\n")
      end

      # The fixes that can be applied: a real paragraph, a known kind, a new text that isn't blank,
      # the same or much longer, and one fix per paragraph. A reply that isn't JSON fixes nothing.
      def fixes_from(text, paragraphs)
        data = JSON.parse(text.to_s[/\{.*\}/m].to_s)
        list = data.is_a?(Hash) ? Array(data["problems"]) : []
        list.select { |problem| problem.is_a?(Hash) }.filter_map do |problem|
          number = problem["paragraph"].to_i
          before = paragraphs[number - 1] if number.between?(1, paragraphs.size)
          after = problem["fix"].to_s.squish
          next unless before && self.class::KINDS.include?(problem["kind"]) && after.present? && after != before &&
                      after.split.size <= before.split.size * MAX_GROWTH
          next if after.match?(SOURCE_TALK) && !before.match?(SOURCE_TALK)

          { "paragraph" => number, "kind" => problem["kind"], "issue" => problem["issue"].to_s.squish.first(200),
            "before" => before, "after" => after }
        end.uniq { |fix| fix["paragraph"] }
      rescue JSON::ParserError
        Rails.logger.warn("The script check's answer wasn't JSON; the script is kept as written")
        []
      end
  end
end
