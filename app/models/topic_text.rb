# Whether a new video's topic has real words in it, checked in code before any paid call. A topic
# of keyboard-mashed letters ("sdfkjh", "asdkjhqwe") started a whole run (research, script, pictures)
# about nothing. The check is loose on purpose: a topic passes when any one word in it looks like a
# word, so names, acronyms (NBA, WW2) and odd spellings still go through, and a topic in a script
# other than Latin (Urdu, Arabic, Chinese) is always let through, since letters alone can't tell.
module TopicText
  VOWELS = "aeiouy".freeze
  # Six consonants in a row is mashing; real words reach five at most (angstrom, strengths).
  CONSONANT_RUN = /[b-df-hj-np-tv-xz]{6,}/
  # The same letter three times running (aaaa, hhhh): no English word does this.
  TRIPLED = /(\p{L})\1\1/
  # A chunk typed again and again (jkjkjk, abcabcabc), or a long one typed twice (kajsbdkajsbd).
  # Couscous and bonbon (8 letters or fewer, twice) still pass.
  REPEATED = /\A(.{1,4})\1{2,}\z|\A(.{5,})\2\z/
  # Runs along a keyboard row. None of these is inside an English word ("erty", in property, is left out).
  KEYBOARD_RUNS = %w[qwer wert rtyu tyui yuio uiop asdf sdfg dfgh fghj ghjk hjkl zxcv xcvb cvbn vbnm].freeze

  # Shown as "Topic needs real words: ...".
  MESSAGE = "needs real words: write a few words about what the video is about, like " \
            "\"How the Panama Canal was dug\"".freeze

  module_function

  # True when the topic has at least one word that looks real.
  def real?(text)
    text = text.to_s
    return true if text.match?(/[^\p{Latin}\p{Common}\p{Inherited}]/) # another script: can't judge

    text.scan(/[\p{L}\p{N}'’-]+/).any? { |token| word?(token) }
  end

  def word?(token)
    letters = token.downcase.gsub(/[^\p{L}]/, "")
    return token.match?(/\p{N}/) if letters.empty? # "1912" is a topic; "'-" isn't

    # Short: an acronym (NBA, TV), a number with letters (WW2) or a word with a vowel (sea, Ra).
    if letters.length <= 3
      return token.match?(/\A\p{Lu}{2,}\z/) || token.match?(/\p{N}/) || letters.count(VOWELS).positive? ||
             letters.unicode_normalize(:nfd).match?(/[^a-z]/)
    end

    plain = letters.unicode_normalize(:nfd).gsub(/[^a-z]/, "")
    return true if plain.length < letters.length / 2 # mostly accented or non-ASCII letters: let it through

    plain.count(VOWELS).positive? && !plain.match?(CONSONANT_RUN) && !plain.match?(TRIPLED) &&
      !plain.match?(REPEATED) && KEYBOARD_RUNS.none? { |run| plain.include?(run) }
  end
end
