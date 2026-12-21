# The single tools in the sidebar's Create group: a form for one kind of thing (video, image,
# speech, text) with a model picker, and the user's past results of that kind.
class CreationsController < ApplicationController
  TITLES = { "video" => "Video studio", "image" => "Image studio", "speech" => "Text to speech" }.freeze
  # Tools with a form so far; the others say "Models coming soon".
  FORMS = %w[speech image video].freeze
  # The model a new result starts on: for video, Balanced (Wan 3.0), as films do; FLUX costs 70% more.
  DEFAULT_MODELS = { "video" => Film::DEFAULT_MODEL_KEY }.freeze
  DEFAULT_OPTIONS = {
    "speech" => { "voice" => Ai::SpeechGenerator::VOICES.keys.first, "speed" => 1.0 },
    "image" => { "style" => "photo", "size" => "1536x1024" },
    "video" => { "style" => "cinematic", "shape" => "landscape", "duration" => 5, "resolution" => "720p", "sound" => true }
  }.freeze

  before_action :set_kind
  rate_limit to: 10, within: 1.minute, only: :enhance,
             with: -> { render json: { error: "Too many tries. Wait a minute and try again." }, status: :too_many_requests }

  def index
    @models = CreationModels.for(@kind)
    default = @models.find { |model| model.key == DEFAULT_MODELS[@kind] } || @models.first
    @creation = current_user.creations.build(kind: @kind, model_key: default&.key, options: DEFAULT_OPTIONS.fetch(@kind, {}))
    reuse_settings(params[:from]) if params[:from]
    animate(params[:animate]) if params[:animate] && @kind == "video"
    # A film's takes are listed on the film's own page, not here.
    @creations = current_user.creations.where(kind: @kind, film_shot_id: nil).where.not(id: Creation.character_pictures).recent.limit(20).with_attached_file
    if @kind == "video"
      @films = current_user.films.by_hand.recent.includes(shots: [ :takes, :start_image_attachment ]).limit(12).reject(&:untouched?)
      @agent_films = current_user.films.directed.recent.includes(shots: :takes).limit(12)
    end
    @characters = current_user.characters.recent.with_attached_picture if @kind.in?(%w[image video])
    @creation.character_id = params[:character] if params[:character] && @characters&.any? { |character| character.id == params[:character].to_i }
    # A character goes only to an engine that can take its picture.
    @creation.model_key = @models.find(&:references)&.key || @creation.model_key if @creation.character_id && !@creation.model&.references
    @samples = VoiceSample.where(voice_name: Ai::SpeechGenerator::VOICES.keys).index_by(&:voice_name) if @kind == "speech"
  end

  def create
    attributes = creation_params.merge(kind: @kind)
    start_from = attributes.delete(:start_from)
    attributes[:input_image] = start_image(start_from) if @kind == "video" && attributes[:input_image].blank? && start_from.present?
    character_id = attributes.delete(:character_id)
    attributes[:character] = current_user.characters.find_by(id: character_id) if @kind == "image" && character_id.present?
    creation = Creation.start!(current_user, attributes.compact)
    if creation.persisted?
      redirect_to creations_path(@kind), notice: "Working on it. #{helpers.pluralize(creation.credits_charged, "credit")} charged."
    else
      redirect_to creations_path(@kind), alert: creation.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    redirect_to creations_path(@kind), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  # "Remove" on a failed result (its credits were already refunded). Finished results stay. Any cost
  # recorded for it stays the user's, so spending totals don't change.
  def destroy
    creation = current_user.creations.find(params[:id])
    if creation.failed?
      creation.api_usages.update_all(user_id: current_user.id)
      creation.destroy!
      redirect_to creations_path(@kind), notice: "Removed."
    else
      redirect_to creations_path(@kind), alert: "Only results that failed can be removed."
    end
  end

  # AI Enhance (Video studio and film shots): rewrites the user's idea as a detailed shot description,
  # or on a film shot writes it from the narration. Free to the user for now; the call's cost is
  # recorded against them.
  def enhance
    return head(:not_found) unless @kind == "video"

    prompt = params[:prompt].to_s.strip
    narration = params[:narration].to_s.strip.first(FilmShot::MAX_NARRATION)
    if prompt.empty? && narration.empty?
      return render(json: { error: "Write the narration or describe the shot first." }, status: :unprocessable_entity)
    end

    result = Ai::PromptEnhancer.new.call(
      prompt: prompt.first(Creation::MAX_VIDEO_PROMPT),
      duration: params[:duration].to_i.presence_in(CreationModels.video_durations) || CreationModels.video_durations.first,
      shape: params[:shape].presence_in(Creation::VIDEO_SHAPES.keys) || "landscape",
      starts_from_picture: params[:starts_from_picture] == "true",
      narration: narration, previous_scene: params[:previous_scene].to_s.strip.first(Creation::MAX_VIDEO_PROMPT)
    )
    current_user.api_usages.create!(provider: result.provider, operation: "enhance_prompt", units: 1, cost_usd: result.cost_usd)
    render json: { prompt: result.prompt }
  rescue Ai::Error => e
    Rails.logger.error("AI Enhance failed: #{e.message}")
    render json: { error: "AI Enhance isn't available right now. Your text is unchanged." }, status: :bad_gateway
  end

  private
    def set_kind
      @kind = params[:kind]
      @title = TITLES.fetch(@kind)
    end

    # "Try again" and "Use this prompt again" open the form filled in from one of the user's results.
    def reuse_settings(id)
      source = current_user.creations.find_by(id: id, kind: @kind) or return
      @creation.prompt = source.prompt
      @creation.options = @creation.options.merge(source.options.slice(*DEFAULT_OPTIONS.fetch(@kind, {}).keys))
      @creation.model_key = source.model_key if @models.any? { |model| model.key == source.model_key }
      @creation.character = source.character
      @start_from = source if source.input_image.attached?
    end

    # "Animate" on an image result: Video studio opens with that image as the starting picture.
    def animate(id)
      source = current_user.creations.find_by(id: id, kind: "image")
      @start_from = source if source&.file&.attached?
    end

    # The picture a video starts from when it comes from one of the user's results: an image
    # result's file, or the starting picture of an earlier video.
    def start_image(id)
      source = current_user.creations.find_by(id: id) or return
      attachment = source.kind == "image" ? source.file : source.input_image
      attachment.blob if attachment.attached?
    end

    def creation_params
      permitted = params.expect(creation: [ :model_key, :prompt, :input_image, :start_from, :character_id,
                                            { options: %i[voice speed style size shape duration resolution sound] } ])
      permitted[:options] = permitted[:options].to_h if permitted[:options]
      permitted
    end
end
