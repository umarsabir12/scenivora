# A project's pronunciation list: words the voice gets wrong => how to spell them so it says them
# right ("Abdülmecid" => "Abdul-meh-jeed"). Only the text sent to the voice changes; the script and
# captions keep the real spelling. Written one per line as "Abdülmecid = Abdul-meh-jeed".
module Pronunciations
  MAX = 50

  def self.parse(text)
    text.to_s.lines.filter_map do |line|
      word, said = line.split("=", 2).map { |part| part.to_s.strip }
      [ word.first(60), said.first(80) ] if word.present? && said.present?
    end.first(MAX).to_h
  end

  def self.to_text(map)
    map.map { |word, said| "#{word} = #{said}" }.join("\n")
  end

  # Whole words only, so "Ali" doesn't change "Alice"; any case.
  def self.apply(text, map)
    map.sort_by { |word, _| -word.length }.reduce(text.to_s) do |result, (word, said)|
      result.gsub(/(?<![\p{L}\p{N}])#{Regexp.escape(word)}(?![\p{L}\p{N}])/i, said)
    end
  end
end
