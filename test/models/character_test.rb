require "test_helper"

class CharacterTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
  end

  def jpeg = { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" }

  test "needs a name and a JPEG, PNG or WebP picture" do
    assert_not @user.characters.build(name: "", picture: jpeg).valid?
    assert_not @user.characters.build(name: "Captain").valid?
    gif = @user.characters.build(name: "Captain", picture: { io: StringIO.new("GIF89a"), filename: "c.gif", content_type: "image/gif" })
    assert_not gif.valid?
    assert @user.characters.build(name: "Captain", picture: jpeg).valid?
  end

  test "saved from an image, it keeps its own copy of the picture" do
    creation = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "A captain", status: "ready",
                                       options: { "style" => "photo", "size" => "1536x1024" })
    creation.file.attach(jpeg)

    character = Character.from_creation(@user, creation, name: "Captain")
    character.save!

    assert_equal "\xFF\xD8jpeg".b, character.picture.download
    assert_not_equal creation.file.blob, character.picture.blob
    assert_equal "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8jpeg".b)}", character.data_uri
  end

  test "an image made with a character only goes to an engine that can use it, and only the owner's" do
    character = @user.characters.create!(name: "Captain", picture: jpeg)
    options = { "style" => "photo", "size" => "1536x1024" }

    assert @user.creations.build(kind: "image", model_key: "runware-flux-3-1", prompt: "At sea", options: options, character: character).valid?
    openai = @user.creations.build(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "At sea", options: options, character: character)
    assert_not openai.valid?
    assert_includes openai.errors.full_messages.sole, "can't use a character yet. Pick Photoreal."
    other = users(:two).creations.build(kind: "image", model_key: "runware-flux-3-1", prompt: "At sea", options: options, character: character)
    assert_not other.valid?
  end

  test "a user keeps up to the limit" do
    Character::LIMIT.times { |index| @user.characters.create!(name: "C#{index}", picture: jpeg) }
    assert_not @user.characters.build(name: "One more", picture: jpeg).valid?
  end
end
