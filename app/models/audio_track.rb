class AudioTrack < ApplicationRecord
  MUSIC_TYPES = %w[audio/mpeg audio/mp4 audio/x-m4a audio/aac audio/wav audio/x-wav audio/vnd.wave
                   audio/ogg application/ogg audio/flac audio/x-flac audio/webm].freeze
  MAX_MUSIC_BYTES = 40.megabytes
  MAX_MUSIC_VOLUME = 50

  belongs_to :project
  has_one_attached :file

  enum :kind, { voice: "voice", music: "music" }, validate: true
  enum :status, { pending: "pending", processing: "processing", ready: "ready", failed: "failed" },
    default: "pending", validate: true

  # Only when it changes: tracks made with a voice that has since been replaced stay valid.
  validates :voice_name, inclusion: { in: Ai::SpeechGenerator::VOICES.keys }, if: -> { voice? && (new_record? || voice_name_changed?) }
  # 0.8 to 1.4: Shorts read at 1.3 (Ai::SpeechGenerator::SHORT_SPEED).
  SPEED_RANGE = (0.8..1.4).freeze
  validates :speed, numericality: { greater_than_or_equal_to: SPEED_RANGE.min, less_than_or_equal_to: SPEED_RANGE.max }, if: :voice?
  validates :duration_ms, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :volume, numericality: { only_integer: true, in: 0..MAX_MUSIC_VOLUME }, if: :music?
  validates :title, presence: true, if: :music?
  validate :file_attached_when_ready
  validate :acceptable_music_file, if: -> { music? && file.attached? }

  def confirmed?
    confirmed_at.present?
  end

  # What a voice was made from: the script, and the project's pronunciations when it has any (so
  # tracks made before them keep matching).
  def self.digest_for(script, pronounce)
    return script.digest if pronounce.blank?

    Digest::SHA256.hexdigest([ script.digest, pronounce.sort ].to_json)
  end

  # True when the script or the pronunciations changed after this track was generated.
  def stale_for?(script)
    ready? && script.present? && script_digest != self.class.digest_for(script, project.pronunciations)
  end

  private
    def acceptable_music_file
      errors.add(:file, "must be an MP3, M4A, WAV, OGG or FLAC file") unless MUSIC_TYPES.include?(file.content_type)
      errors.add(:file, "must be smaller than 40 MB") if file.byte_size > MAX_MUSIC_BYTES
    end

    def file_attached_when_ready
      errors.add(:file, "must be attached before the track is ready") if ready? && !file.attached?
    end
end
