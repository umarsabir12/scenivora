# Admin > Users: everyone who signed up, with their credits and what they've made and cost; one
# user's page adds or removes credits and makes them an admin (or not).
class Admin::UsersController < Admin::BaseController
  before_action :set_user, except: :index

  def index
    @users = User.order(created_at: :desc)
    @projects = Project.group(:user_id).count
    @creations = Creation.group(:user_id).count
    @spend = ApiUsage.since(30.days.ago).sum_by_user
  end

  def show
    @projects = @user.projects.order(created_at: :desc).limit(20)
    @costs = ApiUsage.where(project_id: @projects.map(&:id)).group(:project_id).sum(:cost_usd)
    @transactions = @user.credit_transactions.includes(:project).order(created_at: :desc, id: :desc).limit(20)
    @spend = ApiUsage.since(30.days.ago).for_user(@user).sum(:cost_usd)
  end

  # Adds (a positive amount) or takes away (negative) credits.
  def credits
    amount = Integer(params[:amount], exception: false)
    return redirect_to(admin_user_path(@user), alert: "Enter a whole number of credits, e.g. 100 or -50.") if amount.nil? || amount.zero?

    changed = @user.adjust_credits_by_admin!(amount)
    redirect_to admin_user_path(@user),
                notice: "#{changed.negative? ? "Removed" : "Added"} #{helpers.pluralize(changed.abs, "credit")}. Balance: #{@user.reload.credits_balance}."
  end

  # Makes the user an admin, or not. An admin can't remove their own admin.
  def admin
    return redirect_to(admin_user_path(@user), alert: "You can't remove your own admin.") if @user == current_user

    @user.update!(admin: params[:admin] == "1")
    redirect_to admin_user_path(@user), notice: @user.admin? ? "#{@user.email} is now an admin." : "#{@user.email} is no longer an admin."
  end

  private
    def set_user
      @user = User.find(params[:id])
    end
end
