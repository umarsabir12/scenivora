# My media: everything the user made in the studios (Video studio, Image studio, Text to speech)
# that's ready, newest first, filtered by kind, and the films joined in Video studio ("Direct multiple
# clips"). The studios still list their own results too.
class MediaController < ApplicationController
  KINDS = { "video" => "Videos", "image" => "Images", "speech" => "Voice-overs" }.freeze
  FILMS = "film".freeze
  LIMIT = 60

  def index
    @kind = params[:kind].presence_in([ *KINDS.keys, FILMS ])
    ready = current_user.creations.ready.joins(:file_attachment).where.not(id: Creation.character_pictures)
    films = current_user.films.ready.joins(:file_attachment)
    @counts = ready.group(:kind).count.merge(FILMS => films.count)
    @creations = @kind == FILMS ? {} : (@kind ? ready.where(kind: @kind) : ready).recent.limit(LIMIT).with_attached_file.group_by(&:kind)
    @films = @kind.in?([ nil, FILMS ]) ? films.recent.limit(LIMIT).with_attached_file : []
  end
end
