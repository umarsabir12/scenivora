module VoicesHelper
  # Where a voice sample plays from: a shipped file first, then a generated one. Nil if neither exists.
  def voice_sample_source(voice_name, sample)
    VoiceSample.static_url(voice_name) || (rails_blob_path(sample.file, disposition: "inline") if sample&.file&.attached?)
  end

  def duration_label(milliseconds)
    total_seconds = (milliseconds / 1000.0).round
    format("%d:%02d", total_seconds / 60, total_seconds % 60)
  end
end
