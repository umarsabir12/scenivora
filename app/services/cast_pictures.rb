# Keeps a video's cast looking the same from scene to scene. FLUX 3 klein, which makes the other AI
# pictures, takes no reference picture, so project 66's Thanh had a different face in each scene and
# was a Western woman in one. Each cast member (Project#cast) gets one picture of their face in the
# video's look, made once on MODEL_KEY and kept on the project (cast_pictures); a scene that names them
# (Scene#cast_in) is then made on the same model with their pictures sent along (GenerateSceneImageJob).
class CastPictures
  # FLUX 3.1: Runware's model that takes reference pictures (config/creation_models.yml), tested
  # 2026-12-04 with an Image studio character (same face and clothes in a new scene).
  MODEL_KEY = "runware-flux-3-1".freeze
  SIZE = "1024x1024".freeze
  # The face alone, from forehead to chin: project 67's head-and-shoulders pictures gave Thanh and her
  # husband the same blue T-shirt in every scene, matching ones when together, though the scenes were
  # told to keep only the face. Version 2 of the pictures (FILE_VERSION).
  PROMPT = "Tight close-up of the face of %<name>s (%<looks>s), framed from forehead to chin, facing the camera " \
           "with a calm expression, against a plain light background.".freeze
  FILE_VERSION = 2
  # The key for Postgres' advisory lock (with the project's id): a video's AI images are made in
  # parallel, and two jobs each making Thanh would give her two faces.
  LOCK_KEY = 6601

  def self.model
    CreationModels.find("image", MODEL_KEY)
  end

  # The generator for a scene with cast pictures: MODEL_KEY at its own sizes.
  def self.generator
    Ai::ImageGenerator.new(provider: model.provider, model: model.model, sizes: model.sizes)
  end

  def initialize(project, generator: nil)
    @project = project
    @generator = generator
  end

  # The pictures of these cast members in this look, as data URIs, making any that's missing. One that
  # can't be made is left out (the scene is then made without it).
  def references_for(people, style)
    people.filter_map { |person| picture_for(person, style) }
  end

  def picture_for(person, style)
    existing(person, style) || make(person, style)
  rescue Ai::OutOfCredits
    raise
  rescue Ai::Error => e
    Rails.logger.warn("Cast picture of #{person["name"]} failed for project #{@project.id}: #{e.message}")
    nil
  end

  private
    def make(person, style)
      Project.transaction do
        Project.connection.execute("SELECT pg_advisory_xact_lock(#{LOCK_KEY}, #{@project.id.to_i})")
        existing(person, style) || begin
          prompt = format(PROMPT, name: person["name"], looks: person["looks"].to_s.squish.chomp("."))
          result = (@generator || self.class.generator).call(prompt: prompt, style: style, real_person: true,
                                                              custom_style: @project.custom_look, size: SIZE)
          @project.api_usages.create!(provider: result.provider, operation: "cast_picture", units: 1, cost_usd: result.cost_usd)
          @project.cast_pictures.attach(io: StringIO.new(result.image), filename: filename(person, style),
                                        content_type: result.content_type)
          data_uri(result.content_type, result.image)
        end
      end
    end

    def existing(person, style)
      attachment = @project.cast_pictures.reload.find { |picture| picture.filename.to_s == filename(person, style) }
      data_uri(attachment.content_type, attachment.download) if attachment
    end

    def filename(person, style)
      "cast-v#{FILE_VERSION}-#{person["name"].to_s.parameterize}-#{style}.jpg"
    end

    def data_uri(content_type, bytes)
      "data:#{content_type};base64,#{Base64.strict_encode64(bytes)}"
    end
end
