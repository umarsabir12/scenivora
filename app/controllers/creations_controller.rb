# The single tools in the sidebar's Create group: a form for one kind of thing (video, image,
# speech, text) with a model picker, and the user's past results of that kind.
class CreationsController < ApplicationController
  TITLES = { "video" => "Create video", "image" => "Create image", "speech" => "Text to speech", "text" => "Write text" }.freeze
  # Tools with a form so far; the others say "Models coming soon".
  FORMS = %w[speech image video].freeze
  DEFAULT_OPTIONS = {
    "speech" => { "voice" => Ai::SpeechGenerator::VOICES.keys.first, "speed" => 1.0 },
    "image" => { "style" => "photo", "size" => "1536x1024" },
    "video" => { "style" => "cinematic", "shape" => "landscape", "duration" => 5, "resolution" => "720p", "sound" => true }
  }.freeze

  before_action :set_kind

  def index
    @models = CreationModels.for(@kind)
    @creation = current_user.creations.build(kind: @kind, model_key: @models.first&.key, options: DEFAULT_OPTIONS.fetch(@kind, {}))
    reuse_settings(params[:from]) if params[:from]
    animate(params[:animate]) if params[:animate] && @kind == "video"
    @creations = current_user.creations.where(kind: @kind).recent.limit(20).with_attached_file
    @samples = VoiceSample.where(voice_name: Ai::SpeechGenerator::VOICES.keys).index_by(&:voice_name) if @kind == "speech"
  end

  def create
    attributes = creation_params.merge(kind: @kind)
    start_from = attributes.delete(:start_from)
    attributes[:input_image] = start_image(start_from) if @kind == "video" && attributes[:input_image].blank? && start_from.present?
    creation = Creation.start!(current_user, attributes.compact)
    if creation.persisted?
      redirect_to creations_path(@kind), notice: "Working on it. #{helpers.pluralize(creation.credits_charged, "credit")} charged."
    else
      redirect_to creations_path(@kind), alert: creation.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    redirect_to creations_path(@kind), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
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
      @start_from = source if source.input_image.attached?
    end

    # "Animate" on an image result: Create video opens with that image as the starting picture.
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
      permitted = params.expect(creation: [ :model_key, :prompt, :input_image, :start_from,
                                            { options: %i[voice speed style size shape duration resolution sound] } ])
      permitted[:options] = permitted[:options].to_h if permitted[:options]
      permitted
    end
end
