# Characters (Create > Create characters): the people Image studio can keep the same. My characters
# lists them (search, filter by look, Use, Open); New character makes one: four draft faces drawn from
# a description on a cheap engine, "More like this one" for four more like the picked face, then
# Save character; or an uploaded photo. "Save as character" in Image studio's viewer also lands here.
# Removing a character keeps the images made with it.
class CharactersController < ApplicationController
  rate_limit to: 10, within: 1.minute, only: :suggest,
             with: -> { render json: { error: "Too many tries. Wait a minute and try again." }, status: :too_many_requests }

  def index
    characters = current_user.characters.recent.includes(:portrait).with_attached_picture.with_attached_angles.to_a
    @looks = characters.filter_map(&:style).uniq
    @look = params[:look].presence_in(@looks)
    @query = params[:q].to_s.strip
    @characters = characters.select do |character|
      (@look.nil? || character.style == @look) &&
        (@query.empty? || [ character.name, character.description ].compact.any? { |text| text.downcase.include?(@query.downcase) })
    end
    @uses = Creation.where(character_id: characters.map(&:id)).group(:character_id).count
    @total = characters.size
    @starters = StarterCharacter.ready
    @added = characters.filter_map(&:starter_key)
  end

  # "Add to my characters" on a Starter cast card: free.
  def add_starter
    starter = StarterCharacter.find(params[:key]) or raise ActiveRecord::RecordNotFound
    character = Character.from_starter(current_user, starter)
    if character.save
      redirect_to characters_path, notice: "#{character.name} is added. Press Use to make a picture with them."
    else
      redirect_to characters_path, alert: character.errors.full_messages.to_sentence
    end
  end

  # New character: the form, and the draft faces of this session (?session=), newest first.
  def new
    @session = params[:session].presence || SecureRandom.uuid
    @drafts = current_user.creations.character_drafts.where("creations.options @> ?", { session: @session }.to_json)
                          .recent.with_attached_file.to_a
    latest = @drafts.first&.options || {}
    @name = params[:name] || latest["name"]
    @description = latest["description"]
    @style = latest["style"] || "photo"
    @picked = @drafts.find { |draft| draft.id == params[:picked].to_i } || @drafts.find { |draft| draft.ready? && draft.file.attached? }
    @draft_model = CreationModels.find("image", Character::DRAFT_MODEL)
  end

  # "Make 4 new faces" (from the description) and "More like this one" (like=<draft id>).
  def drafts
    session = params[:session].presence || SecureRandom.uuid
    like_id = params[:more].present? ? params[:creation_id] : params[:like]
    like = current_user.creations.character_drafts.find_by(id: like_id) if like_id.present?
    drafts, error = Character.make_drafts!(current_user, name: params[:name], description: params[:description],
                                           style: params[:style], session: session, like: like)
    if error
      redirect_to new_character_path(session: session, name: params[:name]), alert: error
    else
      redirect_to new_character_path(session: session, anchor: "drafts"),
                  notice: "Drawing #{drafts.size} faces. #{helpers.pluralize(drafts.sum(&:credits_charged), "credit")} charged."
    end
  rescue User::InsufficientCredits
    redirect_to new_character_path(session: session, name: params[:name]),
                alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  def create
    character =
      if params[:creation_id].present?
        Character.from_creation(current_user, current_user.creations.find_by(id: params[:creation_id], kind: "image"), name: params[:name])
      else
        current_user.characters.build(name: params[:name], picture: params[:picture])
      end

    if character.save
      redirect_to characters_path, notice: "#{character.name} is saved. Press Use to make a picture with them."
    else
      back = params[:session].present? ? new_character_path(session: params[:session], picked: params[:creation_id]) : new_character_path
      redirect_to back, alert: character.errors.full_messages.to_sentence
    end
  end

  # Open: the character large, with the images made with them, and Rename.
  def show
    @character = current_user.characters.find(params[:id])
    @images = @character.creations.ready.recent.with_attached_file.limit(12)
  end

  def update
    character = current_user.characters.find(params[:id])
    if character.update(name: params[:name])
      redirect_to character_path(character), notice: "Renamed to #{character.name}."
    else
      redirect_to character_path(character), alert: character.errors.full_messages.to_sentence
    end
  end

  # "Suggest with AI": writes how the character looks from its name (and the user's notes). Free to the
  # user for now, like AI Enhance; the call's cost is recorded against them.
  def suggest
    name = params[:name].to_s.strip.first(Character::MAX_NAME)
    notes = params[:description].to_s.strip.first(Character::MAX_DESCRIPTION)
    return render(json: { error: "Type a name first." }, status: :unprocessable_content) if name.blank? && notes.blank?

    result = Ai::CharacterDescriber.new.call(name: name, notes: notes)
    current_user.api_usages.create!(provider: result.provider, operation: "suggest_character", units: 1, cost_usd: result.cost_usd)
    render json: { description: result.description }
  rescue Ai::CharacterDescriber::Refused
    render json: { error: "The Prophet ﷺ and his Companions are never drawn." }, status: :unprocessable_content
  rescue Ai::Error => e
    Rails.logger.error("Suggest character failed: #{e.message}")
    render json: { error: "Suggest isn't available right now. Your text is unchanged." }, status: :bad_gateway
  end

  def destroy
    character = current_user.characters.find(params[:id])
    character.destroy!
    redirect_to characters_path, notice: "#{character.name} is removed. Images made with them stay."
  end
end
