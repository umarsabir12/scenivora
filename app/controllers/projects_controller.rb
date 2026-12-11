class ProjectsController < ApplicationController
  FILTERS = %w[in_progress rendered].freeze
  # Cards per "Show more": a multiple of the grid's three columns.
  PER_PAGE = 24

  before_action :set_project, only: :show

  def index
    @filter = params[:filter].presence_in(FILTERS)
    @query = params[:q].to_s.squish.first(100)
    @page = [ params[:page].to_i, 1 ].max
    scope = searched(filtered(current_user.projects.order(created_at: :desc)))
    @matching = scope.count
    # "Show more" loads every card so far again, so the page stays one list with no paging gem.
    @projects = scope.limit(PER_PAGE * @page).with_attached_thumbnail.includes(scenes: { images: { file_attachment: :blob } }).to_a
    # The first card the next "Show more" adds, which that page opens on.
    @next_first_id = scope.offset(@projects.size).pick(:id) if @matching > @projects.size
    @counts = { nil => current_user.projects.count, "in_progress" => current_user.projects.where.not(status: "rendered").count,
                "rendered" => current_user.projects.rendered.count }
  end

  # A project opens on its storyboard.
  def show
    redirect_to project_scenes_path(@project)
  end

  # New video, or New Short (/projects/new/short), which sets the format.
  def new
    @project = current_user.projects.build(video_type: "documentary", target_length_minutes: 6)
    @project.video_format = params[:video_format]
  end

  # "Create video": saves the brief and starts research, script, scenes and pictures, then opens
  # the storyboard, which shows the progress.
  def create
    @project = current_user.projects.build(project_params)
    @project.tone = @project.video_type.tone

    if @project.all_ai_credits > current_user.credits_balance
      @project.errors.add(:base, "An AI image for every scene needs about #{@project.all_ai_credits} credits at this length, and you have " \
                                 "#{current_user.credits_balance}. Pick Real pictures first, a shorter length, or add credits.")
      render :new, status: :unprocessable_entity
    elsif @project.save
      @project.start_production!
      redirect_to project_scenes_path(@project), notice: "Creating your video. This page updates as it goes."
    else
      render :new, status: :unprocessable_entity
    end
  end

  private
    def set_project
      @project = current_user.projects.find(params[:id])
    end

    def project_params
      params.expect(project: %i[video_type video_format image_mode custom_look voice_name prompt target_length_minutes instructions look_notes ai_look])
    end

    # Projects whose title or brief has the words typed, in any case.
    def searched(scope)
      return scope if @query.blank?

      pattern = "%#{Project.sanitize_sql_like(@query)}%"
      scope.where("projects.title ILIKE :pattern OR projects.prompt ILIKE :pattern", pattern: pattern)
    end

    def filtered(scope)
      case @filter
      when "in_progress" then scope.where.not(status: "rendered")
      when "rendered" then scope.rendered
      else scope
      end
    end
end
