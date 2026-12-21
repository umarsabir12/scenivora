Rails.application.routes.draw do
  devise_for :users, controllers: {
    sessions: "users/sessions",
    registrations: "users/registrations"
  }

  # Signed-in users land on New video; visitors see the landing page.
  authenticated :user do
    root "projects#new", as: :authenticated_root
  end
  root "landing#home"
  get "pricing", to: "pricing#show"
  get "privacy", to: "legal#privacy"
  get "terms", to: "legal#terms"
  get "contact", to: "legal#contact"
  # The YouTube landing page for visitors. Signed in, /youtube is the user's channels (below).
  unauthenticated :user do
    get "youtube", to: "landing#show", as: :youtube_landing
  end

  # Everything made in the studios, in one place (sidebar: Create > My media).
  get "media", to: "media#index", as: :media

  # The Admin dashboard: its own accounts and login (/admin/sign_in), apart from the user app.
  devise_for :admins, path: "admin", skip: %i[registrations passwords], controllers: { sessions: "admin/sessions" }
  namespace :admin do
    root "dashboard#show"
    get "analytics", to: "analytics#show", as: :analytics
    resources :users, only: %i[index show] do
      post :credits, on: :member
    end
    resources :projects, only: :index
    resources :jobs, only: :index do
      post :retry, on: :member
    end
  end

  # Single tools (sidebar's Create group): /create/speech, /create/image, ...
  scope "create/:kind", constraints: { kind: Regexp.union(CreationModels::KINDS) } do
    get "/", to: "creations#index", as: :creations
    post "/", to: "creations#create"
    post "enhance", to: "creations#enhance", as: :enhance_creation_prompt
    delete ":id", to: "creations#destroy", as: :creation
  end

  # Characters, the people Image studio can keep the same: /create/characters
  scope "create" do
    resources :characters, only: %i[index new create show update destroy] do
      collection do
        post :drafts
        post :suggest
        post "starters/:key", action: :add_starter, as: :add_starter
      end
    end
  end

  # Video studio's "Direct multiple clips": /create/video/films/1
  scope "create/video" do
    # Film Agent: Video studio's third tab starts a film the agent plans from a brief.
    resources :film_agents, only: :create, path: "agent"
    resources :films, only: %i[create show update] do
      member do
        post :join
        post :finals
      end
      resources :shots, controller: "film_shots", only: %i[create update destroy] do
        post :reorder, on: :collection
        member do
          post :take
          post :move
          post :keyframe
        end
      end
    end
  end

  # New Short: the same form as New video, made vertical and under a minute.
  get "projects/new/short", to: "projects#new", defaults: { video_format: "short" }, as: :new_short_project
  resources :projects, only: %i[index new create show] do
    resource :voice, only: %i[show create] do
      post :confirm
    end
    resource :scenes, only: %i[show create] do
      post :approve
      post :finish
      patch :narrator
      patch :pronunciations
      post :rewrite
    end
    resource :music, only: %i[show create update destroy], controller: "music" do
      post :upload
    end
    resource :render, only: %i[show create], controller: "renders"
    resource :publish, only: %i[show update], controller: "publish" do
      post :generate
      get :captions
    end
    resource :youtube_upload, only: :create
  end

  # A storyboard scene's narration: edit or delete it, or add an empty scene after it.
  resources :scenes, only: %i[update destroy], controller: "storyboard_scenes" do
    post :add_after, on: :member
  end

  scope "scenes/:scene_id", as: "scene" do
    resources :images, only: :create, controller: "scene_images" do
      post :select, on: :member
    end
    post "search", to: "scene_images#search", as: :search
    delete "image", to: "scene_images#clear", as: :clear_image
    post "ai_image", to: "scene_images#generate", as: :ai_image
  end

  resources :voice_samples, only: :create

  resource :credits, only: :show

  # YouTube channels connected through Google sign-in (sidebar: Account > YouTube).
  # Before the resources, so "callback" isn't taken for a channel id.
  get "youtube/callback", to: "youtube_channels#callback", as: :youtube_callback
  resources :youtube_channels, only: %i[index show destroy], path: "youtube" do
    post :connect, on: :collection
  end

  get "up" => "rails/health#show", as: :rails_health_check
end
