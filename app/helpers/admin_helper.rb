module AdminHelper
  # A provider cost: cents show to a tenth ($0.374), dollars to the cent ($12.40).
  def usd(amount)
    number_to_currency(amount.to_d, precision: amount.to_d.abs < 1 ? 3 : 2)
  end

  # A project's kind for the admin tables: "Short · Motivation" or "Long · Documentary".
  def project_kind(project)
    "#{project.short? ? "Short" : "Long"} · #{project.video_type.name}"
  end

  def youtube_uploaded?(project)
    project.settings.dig("youtube_upload", "status") == "done"
  end
end
