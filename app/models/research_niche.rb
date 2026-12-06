# A niche research is aimed at (config/research_niches.yml): which sites it may search, on top of the
# base sites every video gets. Ai::NichePicker picks one per video from the brief.
class ResearchNiche < Data.define(:key, :name, :description, :domains)
  GENERAL = "general".freeze
  MAX_DOMAINS = 10

  def self.all
    @all ||= config["niches"].map { |entry| new(**entry.symbolize_keys.slice(*members)) }
  end

  def self.find(key) = all.find { |niche| niche.key == key }
  def self.general = find(GENERAL)
  def self.base_domains = config.dig("base", "domains")

  def self.config
    @config ||= YAML.load_file(Rails.root.join("config/research_niches.yml"))
  end

  # The base sites and this niche's, at most MAX_DOMAINS.
  def search_domains
    (self.class.base_domains + domains).uniq.first(MAX_DOMAINS)
  end

  # Which search site a URL is from (a subdomain counts: nih.gov covers ncbi.nlm.nih.gov), or nil when
  # it's from none of them.
  def site_for(url)
    host = URI.parse(url.to_s).host.to_s.downcase.delete_prefix("www.")
    search_domains.find { |domain| host == domain || host.end_with?(".#{domain}") }
  rescue URI::InvalidURIError
    nil
  end
end
