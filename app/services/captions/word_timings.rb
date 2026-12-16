module Captions
  # Estimates when each narrated word is spoken. Each part's measured span is shared among its
  # words by length, so timing is exact at part (paragraph) boundaries and close in between.
  #
  # When the part's pauses were measured (add_pauses), the words are spread over its speech only, not
  # the silence at its start and end, and each pause is matched to the clause break it falls after,
  # so a caption changes when the voice does. Without them, project 56's captions ran a median 0.34 s
  # and up to 2.7 s behind the voice: each part ends in 0.2 to 0.9 s of silence, and the voice pauses
  # at every comma and full stop.
  #
  # A part with the voice's own word timings ("words", from Narration) uses them as they are, so the
  # captions follow the voice word for word; the estimates are the fallback.
  #
  # Voice tracks made before part timings existed have none; their words are spread across the
  # whole narration instead, which is approximate.
  class WordTimings
    Word = Data.define(:text, :start_ms, :end_ms)

    # A silence this close to a part's edge is the part's own lead-in or tail.
    EDGE_MS = 60
    # A pause is matched to a clause break (a word ending in , . ; : ! ? or a closing quote) whose
    # estimated time is this close; one further from any break (a breath) is ignored.
    MAX_SNAP_MS = 1_500
    CLAUSE_END = /[.,;:!?…]["”’)]*\z/
    # A digit is spoken as several letters' worth: "711" is "seven hundred eleven".
    DIGIT = /\d/
    LETTERS_PER_DIGIT = 4

    # The part timings with each part's pauses ("pauses" => [[start_ms, end_ms], ...]) from the silences
    # measured in the joined narration (Media::Ffmpeg#silences).
    def self.add_pauses(timings, silences)
      timings.map do |part|
        start_ms, end_ms = part["start_ms"].to_i, part["end_ms"].to_i
        part.merge("pauses" => silences.select { |from, to| to > start_ms && from < end_ms }.map { |from, to| [ [ from, start_ms ].max, [ to, end_ms ].min ] })
      end
    end

    def initialize(track, script)
      @track = track
      @script = script
    end

    def approximate?
      @track.timings.blank?
    end

    def words
      parts.flat_map { |part| part_words(part) }
    end

    private
      def parts
        return @track.timings if @track.timings.present?

        [ { "text" => @script&.body.to_s, "start_ms" => 0, "end_ms" => @track.duration_ms.to_i } ]
      end

      def part_words(part)
        spoken = Array(part["words"])
        if spoken.any?
          return spoken.map { |text, from, to| Word.new(text: text.to_s, start_ms: from.to_i, end_ms: to.to_i) }
        end

        words = part["text"].to_s.split
        start_ms, end_ms = part["start_ms"].to_i, part["end_ms"].to_i
        pauses = Array(part["pauses"]).map { |from, to| [ from.to_i, to.to_i ] }.sort
        return spread(words, start_ms, end_ms) if pauses.empty? || words.empty?

        lead = pauses.first if pauses.first.first <= start_ms + EDGE_MS
        tail = pauses.last if pauses.last.last >= end_ms - EDGE_MS && pauses.last != lead
        speech_start = lead ? lead.last : start_ms
        speech_end = tail ? tail.first : end_ms
        return spread(words, start_ms, end_ms) if speech_end - speech_start < words.size * 50

        inner = pauses.select { |from, to| from > speech_start && to < speech_end }
        segments(words, speech_start, speech_end, inner).flat_map { |first, last, from, to| spread(words[first..last], from, to) }
      end

      # [first word, last word, start_ms, end_ms] for the stretches of speech between matched pauses.
      # Pauses are taken in order; each is matched to the clause break nearest its estimated time,
      # estimated afresh from the last match, so one long pause doesn't push the rest out of place.
      def segments(words, speech_start, speech_end, pauses)
        weights = words.map { |word| weight(word) }
        breaks = words.each_index.select { |index| index < words.size - 1 && words[index].match?(CLAUSE_END) }
        found = []
        first, from = 0, speech_start
        pauses.each_with_index do |(pause_start, pause_end), index|
          later = pauses.drop(index).sum { |start, stop| stop - start }
          speaking = speech_end - from - later
          left = weights[first..].sum.to_f
          candidates = breaks.select { |word| word >= first }
          best = candidates.min_by { |word| (estimate(from, speaking, weights[first..word].sum / left) - pause_start).abs }
          next unless best && (estimate(from, speaking, weights[first..best].sum / left) - pause_start).abs <= MAX_SNAP_MS

          found << [ first, best, from, pause_start ]
          first, from = best + 1, pause_end
          break if first >= words.size
        end
        first < words.size ? found << [ first, words.size - 1, from, speech_end ] : found
      end

      def estimate(from, speaking, share)
        from + (speaking * share).round
      end

      def weight(word)
        word.gsub(DIGIT, "x" * LETTERS_PER_DIGIT).length + 1
      end

      # One extra unit per word stands in for the gap between words.
      def spread(words, start_ms, end_ms)
        weights = words.map { |word| weight(word) }
        total = weights.sum.to_f
        elapsed = 0

        words.zip(weights).map do |word, weight|
          word_start = start_ms + ((end_ms - start_ms) * elapsed / total).round
          elapsed += weight
          Word.new(text: word, start_ms: word_start, end_ms: start_ms + ((end_ms - start_ms) * elapsed / total).round)
        end
      end
  end
end
