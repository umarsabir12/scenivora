require "test_helper"

class ResearchNicheTest < ActiveSupport::TestCase
  test "every niche searches the base sites and its own, at most 10, and general is there to fall back on" do
    assert ResearchNiche.general
    ResearchNiche.all.each do |niche|
      assert_operator niche.domains.size, :<=, 5, niche.key
      assert_operator niche.search_domains.size, :<=, ResearchNiche::MAX_DOMAINS, niche.key
      assert_equal "en.wikipedia.org", niche.search_domains.first
    end
    assert_equal ResearchNiche.all.map(&:key).uniq, ResearchNiche.all.map(&:key)
  end

  test "a source counts when it's from a search site or one of its subdomains, never from elsewhere" do
    health = ResearchNiche.find("health")

    assert_equal "nih.gov", health.site_for("https://pubmed.ncbi.nlm.nih.gov/123/")
    assert_equal "en.wikipedia.org", health.site_for("https://en.wikipedia.org/wiki/Sleep")
    assert_nil health.site_for("https://www.espn.com/story")
    assert_nil health.site_for("https://notnih.gov/x")
    assert_nil health.site_for("not a url")
  end
end
