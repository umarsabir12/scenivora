module Ai
  # Picks the research niche of a video (ResearchNiche) from its brief, so research searches only the
  # sites that fit: a finance video was researched on ESPN and History.com and kept 7 facts (project 50).
  # It answers with one key from the list; anything else, or a failed call, is "general". One
  # gpt-4o-mini call, about $0.0001.
  class NichePicker
    Result = Data.define(:niche, :provider, :model, :cost_usd)

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You sort a YouTube video's brief into one niche, so its research searches the right websites.
      Pick the one niche the video is mostly about. Reply with JSON only: {"niche": "<key>"}.

      Niches:
      %{niches}
    PROMPT

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # The niche for a brief, never nil: "general" when the answer isn't a niche key or the call fails.
    def call(brief:, video_type: nil)
      niches = ResearchNiche.all.map { |niche| "- #{niche.key}: #{niche.description}" }.join("\n")
      prompt = [ ("Video type: #{video_type}" if video_type), "Brief: #{brief.to_s.squish.first(600)}" ].compact.join("\n")
      result = @generator.call(system_prompt: format(SYSTEM_PROMPT, niches: niches), user_prompt: prompt, temperature: 0, json: true)
      answer = JSON.parse(result.text)
      key = answer.is_a?(Hash) ? answer["niche"].to_s.strip.downcase : nil
      Result.new(niche: ResearchNiche.find(key) || ResearchNiche.general, provider: result.provider, model: result.model,
                 cost_usd: result.cost_usd)
    rescue Ai::Error, JSON::ParserError => e
      Rails.logger.warn("Niche picker fell back to general: #{e.class}: #{e.message}")
      Result.new(niche: ResearchNiche.general, provider: "openai", model: nil, cost_usd: 0)
    end
  end
end
