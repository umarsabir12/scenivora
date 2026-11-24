require "tmpdir"

# One shot of a Film: what happens, how long it runs, and its takes (video creations). The take in
# the film is the one the user picked, or else the newest finished one.
class FilmShot < ApplicationRecord
  belongs_to :film, inverse_of: :shots
  belongs_to :take, class_name: "Creation", optional: true
  has_many :takes, -> { order(:created_at) }, class_name: "Creation", inverse_of: :film_shot

  validates :prompt, length: { maximum: Creation::MAX_VIDEO_PROMPT }
  validate :offered_duration
  before_validation -> { self.position ||= (film.shots.maximum(:position) || 0) + 1 }, on: :create

  def number
    film.shots.index(self).to_i + 1
  end

  def previous
    film.shots.take_while { |shot| shot != self }.last
  end

  def chosen_take
    picked = take if take&.ready? && take.file.attached?
    picked || takes.select { |creation| creation.ready? && creation.file.attached? }.last
  end

  # A continuing shot needs a finished take of the shot before it to start from.
  def waiting_on_previous?
    continues? && previous.present? && previous.chosen_take.nil?
  end

  def making_take?
    takes.any? { |creation| creation.pending? || creation.processing? }
  end

  def credits
    CreationModels.credits_for(film.model, prompt, film.take_options(duration))
  end

  def nearest_duration(seconds)
    film.model.durations.find { |length| length >= seconds } || film.model.durations.max
  end

  # Swaps places with the shot before (-1) or after (+1).
  def move!(step)
    neighbour = film.shots[film.shots.index(self) + step] if film.shots.index(self) + step >= 0
    return unless neighbour

    transaction do
      mine = position
      update_columns(position: neighbour.position)
      neighbour.update_columns(position: mine)
    end
  end

  # The attributes Creation.start! makes this shot's next take with. A shot that continues starts
  # from the last frame of the previous shot's take, cut out with ffmpeg (free).
  def take_attributes(ffmpeg: Media::Ffmpeg.new)
    attributes = { kind: "video", film_shot: self, model_key: film.model_key, prompt: prompt,
                   options: film.take_options(duration) }
    attributes[:input_image] = last_frame_of(previous.chosen_take, ffmpeg) if continues? && previous&.chosen_take
    attributes
  end

  private
    def last_frame_of(creation, ffmpeg)
      Dir.mktmpdir("film-shot-#{id}") do |dir|
        frame = File.join(dir, "last-frame.jpg")
        creation.file.open { |clip| ffmpeg.last_frame(clip.path, frame) }
        ActiveStorage::Blob.create_and_upload!(io: File.open(frame, "rb"), filename: "shot-#{id}-start.jpg", content_type: "image/jpeg")
      end
    end

    def offered_duration
      return unless film&.model

      errors.add(:base, "This engine doesn't make #{duration}-second clips") unless film.model.durations.include?(duration)
    end
end
