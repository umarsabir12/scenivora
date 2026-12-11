require "test_helper"

class StudioHelperTest < ActionView::TestCase
  test "a result's caption leaves out a request opening, so the subject shows" do
    assert_equal "Why Looking Poor Is Still the Smartest", creation_caption("Create me a thumbnail Why Looking Poor Is Still the Smartest")
    assert_equal "A lighthouse at dawn", creation_caption("Make an image of a lighthouse at dawn")
    assert_equal "A cat", creation_caption("Draw me a picture: a cat")
    assert_equal "Cavalry charging", creation_caption("Create a video of cavalry charging")
  end

  test "a prompt that is only a request, or starts with a word like it, is left as it is" do
    assert_equal "A lighthouse at dawn", creation_caption("A lighthouse at dawn")
    assert_equal "Generate image", creation_caption("Generate image")
    assert_equal "Makeup artist at work", creation_caption("makeup artist at work")
    assert_equal "Design thinking poster", creation_caption("Design thinking poster")
  end
end
