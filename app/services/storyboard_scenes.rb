# Lays a script out as storyboard scenes: one per paragraph, since the script is written one shot
# per paragraph. A paragraph much longer than a shot is split at sentences. Until the voice exists,
# each scene's time is estimated from its words; the voice later replaces it with the measured time.
class StoryboardScenes
  PARAGRAPH_BREAK = /\n\s*\n/
  SENTENCE_BOUNDARY = /(?<=[.!?])\s+/
  MAX_WORDS = 45
  WORDS_PER_PIECE = 30
  # A Short changes picture about every 6 seconds: its paragraphs split at about 15 words.
  SHORT_MAX_WORDS = 20
  SHORT_WORDS_PER_PIECE = 15
  MIN_DURATION_MS = 2_000

  Scene = Data.define(:position, :text, :start_ms, :duration_ms)

  # short: a Short's faster pace (SHORT_MAX_WORDS, SHORT_WORDS_PER_PIECE). first_max_ms: the longest the
  # first scene may run, so its narration fits the opening clip; a longer one is split.
  def initialize(text, words_per_minute: Project::WORDS_PER_MINUTE, short: false, first_max_ms: nil)
    @text = text.to_s
    @words_per_minute = words_per_minute
    @first_max_words = first_max_ms && (first_max_ms * words_per_minute / 60_000.0).floor
    @max_words, @words_per_piece = short ? [ SHORT_MAX_WORDS, SHORT_WORDS_PER_PIECE ] : [ MAX_WORDS, WORDS_PER_PIECE ]
  end

  def scenes
    texts = @text.split(PARAGRAPH_BREAK).map(&:squish).reject(&:empty?).flat_map { |paragraph| pieces(paragraph) }
    texts = fit_first(texts.first) + texts.drop(1) if @first_max_words && texts.any?
    start_ms = 0
    texts.each_with_index.map do |text, index|
      duration = self.class.estimated_ms(text, words_per_minute: @words_per_minute)
      scene = Scene.new(position: index + 1, text: text, start_ms: start_ms, duration_ms: duration)
      start_ms += duration
      scene
    end
  end

  def self.estimated_ms(text, words_per_minute: Project::WORDS_PER_MINUTE)
    [ (text.to_s.split.size * 60_000.0 / words_per_minute).round, MIN_DURATION_MS ].max
  end

  # Joins scene texts back into a script, one paragraph per scene.
  def self.script_for(texts)
    texts.map(&:squish).reject(&:empty?).join("\n\n")
  end

  private
    # The first scene cut to @first_max_words: whole sentences while they fit, else up to the last comma
    # that fits, else whole words. The rest becomes the next scene.
    def fit_first(text)
      words = text.split
      return [ text ] if words.size <= @first_max_words

      sentences = text.split(SENTENCE_BOUNDARY)
      kept = sentences.each_with_object([]) do |sentence, taken|
        break taken if (taken + [ sentence ]).join(" ").split.size > @first_max_words

        taken << sentence
      end
      head = if kept.any?
        kept.join(" ")
      else
        limit = words.first(@first_max_words).join(" ")
        comma = last_comma_outside_quotes(limit)
        cut = comma && comma > limit.length / 3 ? limit[0..comma] : limit
        outside_quotes?(cut) ? cut : before_open_quote(cut)
      end
      rest = text.delete_prefix(head).squish
      rest.empty? ? [ head ] : [ head, *pieces(rest) ]
    end

    # No cut inside a quote: project 54 opened 'How did Blockbuster look at Netflix, hear “fifty million
    # dollars,' and its second scene began with the closing quote mark.
    def outside_quotes?(text)
      text.count("“") == text.count("”") && text.count('"').even?
    end

    def last_comma_outside_quotes(text)
      text.enum_for(:scan, ",").map { Regexp.last_match.begin(0) }.reverse.find { |index| outside_quotes?(text[0..index]) }
    end

    # Up to the quote that is still open, or the text when that would leave nothing.
    def before_open_quote(text)
      open = [ text.rindex("“"), text.count('"').odd? ? text.rindex('"') : nil ].compact.max
      head = open ? text[0...open].strip : ""
      head.split.size >= 3 ? head : text
    end

    def pieces(paragraph)
      return [ paragraph ] if paragraph.split.size <= @max_words

      paragraph.split(SENTENCE_BOUNDARY).each_with_object([ +"" ]) do |sentence, groups|
        groups << +"" if groups.last.split.size + sentence.split.size > @words_per_piece && groups.last.present?
        groups.last << " " if groups.last.present?
        groups.last << sentence
      end
    end
end
