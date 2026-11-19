# My media: everything the user made in the studios (Video studio, Image studio, Text to speech)
# that's ready, newest first, filtered by kind. The studios still list their own results too.
class MediaController < ApplicationController
  KINDS = { "video" => "Videos", "image" => "Images", "speech" => "Voice-overs" }.freeze
  LIMIT = 60

  def index
    @kind = params[:kind].presence_in(KINDS.keys)
    ready = current_user.creations.ready.joins(:file_attachment)
    @counts = ready.group(:kind).count
    @creations = (@kind ? ready.where(kind: @kind) : ready).recent.limit(LIMIT).with_attached_file.group_by(&:kind)
  end
end
