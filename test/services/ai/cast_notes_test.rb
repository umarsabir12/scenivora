require "test_helper"

class Ai::CastNotesTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 900, cost_usd: BigDecimal("0.0003"))
    end
  end

  # scenes: by default one line naming everyone in the answer, so each is in the source.
  def notes(answer, scenes: nil, research: nil)
    named = answer.is_a?(Hash) ? Array(answer[:people]).filter_map { |person| person[:name] if person.is_a?(Hash) } : []
    scenes ||= [ "King steps toward Nichols.", "#{named.join(", ")} watch." ]
    generator = FakeGenerator.new(answer.is_a?(String) ? answer : answer.to_json)
    [ Ai::CastNotes.new(generator: generator).call(topic: "MLK and Star Trek", scenes: scenes, research: research), generator ]
  end

  def man(name, **more) = { name: name, sex: "man", ethnicity: "Pakistani", **more }

  test "describes each named person once from sex, age, ethnicity and skin only, with the other names the scenes use" do
    result, generator = notes({ people: [ { name: "Nichelle Nichols", also_called: [ "Uhura", "Nichelle Nichols" ], sex: "Woman", age: 34,
                                            ethnicity: "African American", skin: "dark brown skin", hair: "long", glasses: true } ] },
                              research: { "facts" => [ "Nichols played Uhura." ],
                                          "visual_subjects" => [ { "kind" => "person", "name" => "Gene Roddenberry" },
                                                                 { "kind" => "place", "name" => "The USS Enterprise bridge" } ] })

    assert_equal [ { "name" => "Nichelle Nichols", "also_called" => [ "Nichols", "Uhura" ],
                     "looks" => "a 34-year-old African American woman, dark brown skin" } ], result.people
    assert_equal BigDecimal("0.0003"), result.cost_usd
    assert_includes generator.args[:user_prompt], "- Nichols played Uhura."
    assert_includes generator.args[:user_prompt], "People in the story (describe each one): Gene Roddenberry\n"
    assert_equal 0, generator.args[:temperature]
    assert_includes generator.args[:user_prompt], "- King steps toward Nichols."
    assert_includes generator.args[:system_prompt], "no hair, glasses, beard"
    assert_equal true, generator.args[:json]
  end

  test "the age is the story's year less the birth year, when the model gives both (project 69)" do
    result, generator = notes({ people: [ man("Bruce Lee", born: 1940, year: 1964, age: 32), man("Imran Khan", age: 40),
                                          man("Wasim Akram", born: 1966, year: 3000, age: 25) ] })

    assert_match "a 24-year-old", result.people[0]["looks"]
    assert_match "a 40-year-old", result.people[1]["looks"], "without a birth year the model's age stays"
    assert_match "a 25-year-old", result.people[2]["looks"], "a year in the future isn't believed"
    assert_includes generator.args[:system_prompt], "born"
  end

  test "an age out of range or a missing skin colour is left out, and the article fits the first word" do
    result, = notes({ people: [ man("Yuri Gagarin", age: 0, ethnicity: "Russian"), man("Imran Khan", age: 18, skin: "light brown"),
                                { name: "Indira Gandhi", sex: "woman", age: 50, ethnicity: "Indian" } ] })

    assert_equal [ "a Russian man", "an 18-year-old Pakistani man, light brown skin", "a 50-year-old Indian woman" ],
                 result.people.pluck("looks")
  end

  test "drops people with no name, no sex or no ethnicity, revered religious figures, and anyone past the limit" do
    people = [ man(""), { name: "Gene Roddenberry", sex: "man" }, { name: "Ada Lovelace", ethnicity: "English" },
               man("Prophet Muhammad"), "not a person", *Array.new(Ai::CastNotes::MAX_PEOPLE + 2) { |i| man("Person #{i}") } ]
    result, = notes({ people: people })

    assert_equal Ai::CastNotes::MAX_PEOPLE, result.people.size
    assert_equal "Person 0", result.people.first["name"]
  end

  test "prophets, the Sahaba and the awliya stay out of the cast; people who only share a name, and Christian saints, stay in" do
    kept = [ "Abraham Lincoln", "Mary Seacole", "Omar Bradley", "Moses Malone", "Muhammad Ali", "Saint Augustine" ]
    dropped = [ "Umar ibn al-Khattab", "Abu Bakr", "Prophet Muhammad", "Muhammad ﷺ", "Ali ibn Abi Talib", "Jesus", "Abdul Qadir Jilani",
                "Data Ganj Bakhsh" ]
    result, = notes({ people: (kept + dropped).map { |name| man(name) } })

    assert_equal kept, result.people.pluck("name")
  end

  test "the surname is always one of the other names, past Jr.; a short or single name adds none" do
    result, = notes({ people: [ man("Martin Luther King Jr.", also_called: [ "Dr. King" ]), man("Nichelle Nichols", also_called: [ "Uhura" ]),
                                man("Yao Li"), man("Pelé") ] },
                    scenes: [ "Dr. King meets Nichelle Nichols, who plays Uhura.", "Yao Li and Pelé watch." ])

    assert_equal [ [ "King", "Dr. King" ], [ "Nichols", "Uhura" ], [], [] ], result.people.pluck("also_called")
  end

  test "people and other names the topic, facts and scenes never write are made up, and left out (project 58)" do
    result, = notes({ people: [ man("Producer Name", also_called: [ "Name" ]),
                                man("Gene Roddenberry", also_called: [ "Gene", "The Great Bird" ]) ] },
                    scenes: [ "Gene Roddenberry hears the news." ])

    assert_equal [ { "name" => "Gene Roddenberry", "also_called" => [ "Roddenberry", "Gene" ], "looks" => "a Pakistani man" } ],
                 result.people
  end

  test "an answer that isn't JSON is an error; one with no people is an empty cast" do
    assert_raises(Ai::Error) { notes("not json") }
    assert_equal [], notes({ people: nil }).first.people
  end
end
