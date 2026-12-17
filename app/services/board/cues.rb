module Board
  # When each piece of a scene is drawn: as the narration says its cue (words copied from the scene's
  # narration), found in the voice's word timings. A piece whose cue isn't found is drawn in its
  # turn, halfway between its neighbours. Each starts in time to finish before the scene ends, but
  # never before the piece before it.
  module Cues
    MIN_GAP = 0.15
    # Kept clear at the end of a scene, so its last piece is seen finished.
    END_MARGIN = 0.4

    # cues: each piece's cue, in drawing order. durations: their drawing times in seconds. words:
    # [text, start_ms, end_ms] for the scene's words, from its start. Returns start times in seconds.
    def self.starts(cues, durations, words, scene_seconds)
      tokens = words.map { |text, _, _| normalize(text) }
      found = []
      from = 0
      cues.each do |cue|
        index = find(normalize_words(cue), tokens, from)
        index ||= find(normalize_words(cue), tokens, 0)
        found << (index && words[index][1] / 1000.0)
        from = index + 1 if index
      end
      fill(found, durations, scene_seconds)
    end

    def self.find(needle, tokens, from)
      return if needle.empty?

      (from..(tokens.size - needle.size)).find { |i| tokens[i, needle.size] == needle }
    end

    def self.normalize(word) = word.to_s.downcase.delete("'’").gsub(/[^[:alnum:]]/, "")

    def self.normalize_words(text) = text.to_s.split.map { |word| normalize(word) }.reject(&:empty?)

    # Missing times spread evenly between the found ones, then kept in order and inside the scene.
    def self.fill(times, durations, scene_seconds)
      return [] if times.empty?

      known = times.each_with_index.select { |time, _| time }.map { |time, i| [ i, time ] }
      known.unshift([ -1, 0.0 ]) unless known.first&.first&.zero?
      known.push([ times.size, scene_seconds ]) unless known.last&.first == times.size - 1
      filled = times.dup
      known.each_cons(2) do |(i, from), (j, to)|
        ((i + 1)...j).each { |k| filled[k] = from + (to - from) * (k - i) / (j - i).to_f }
      end

      previous = -MIN_GAP
      filled.each_with_index.map do |time, i|
        latest = [ scene_seconds - durations[i] - END_MARGIN, 0 ].max
        previous = [ [ time, latest ].min, previous + MIN_GAP ].max
      end
    end
  end
end
