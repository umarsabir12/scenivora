module YoutubeChannelsHelper
  # Country names for the codes YouTube Analytics returns most; others are shown as the code.
  COUNTRIES = {
    "US" => "United States", "GB" => "United Kingdom", "CA" => "Canada", "AU" => "Australia", "IN" => "India",
    "PK" => "Pakistan", "BD" => "Bangladesh", "DE" => "Germany", "FR" => "France", "NL" => "Netherlands",
    "IE" => "Ireland", "NZ" => "New Zealand", "ZA" => "South Africa", "NG" => "Nigeria", "KE" => "Kenya",
    "PH" => "Philippines", "AE" => "United Arab Emirates", "SA" => "Saudi Arabia", "EG" => "Egypt", "TR" => "Turkey",
    "ID" => "Indonesia", "MY" => "Malaysia", "BR" => "Brazil", "MX" => "Mexico", "ES" => "Spain", "IT" => "Italy",
    "PT" => "Portugal", "SE" => "Sweden", "NO" => "Norway", "PL" => "Poland"
  }.freeze

  def youtube_country(code)
    COUNTRIES.fetch(code, code)
  end

  # 1234 -> "1.2K", 45535 -> "45.5K".
  def youtube_count(number)
    number_to_human(number.to_i, precision: 3, significant: true, units: { thousand: "K", million: "M", billion: "B" }, format: "%n%u")
  end

  # Seconds as "m:ss".
  def youtube_duration(seconds)
    seconds = seconds.to_i
    format("%d:%02d", seconds / 60, seconds % 60)
  end

  def youtube_hours(minutes)
    number_with_delimiter((minutes.to_f / 60).round(minutes.to_f < 600 ? 1 : 0))
  end

  # A bar's width or height in percent of the largest value, never below a visible sliver.
  def youtube_share(value, max)
    max.to_f.positive? ? [ (value.to_f / max * 100).round(1), 1.5 ].max : 0
  end
end
