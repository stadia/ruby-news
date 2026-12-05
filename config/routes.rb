# typed: false
# rbs_inline: enabled

Rails.application.routes.draw do
  unless Rails.env.production?
    mount Rswag::Ui::Engine => "/api-docs"
    mount Rswag::Api::Engine => "/api-docs"
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html
  draw :madmin

  devise_for :users, path: "", path_names: {
    sign_in: "login", sign_out: "logout", sign_up: "signup",
    password: "passwords", registration: "account"
  }, controllers: {
    sessions: "users/sessions",
    registrations: "users/registrations",
    passwords: "users/passwords",
    confirmations: "users/confirmations",
    omniauth_callbacks: "users/omniauth_callbacks"
  }

  devise_scope :user do
    get "account/password", to: "users/registrations#password", as: :account_password
    get "account/oauth-signup", to: "users/oauth_registrations#new", as: :new_user_oauth_registration
    post "account/oauth-signup", to: "users/oauth_registrations#create", as: :user_oauth_registration
  end

  get "account/blog", to: "blog_posts#index", as: :account_blog

  namespace :api do
    namespace :v1 do
      namespace :auth do
        post :refresh, to: "tokens#refresh"

        # Devise 컨트롤러는 매핑 스코프 안에서만 resource를 해석할 수 있다.
        devise_scope :user do
          post   :login,  to: "sessions#create"
          delete :logout, to: "sessions#destroy"
        end
      end

      resource :account, only: %i[show], controller: :account

      get "feed", to: "feed#show", as: :feed
      get "home", to: "home#show", as: :home
      get "meta", to: "meta#show", as: :meta
      get "sidebar", to: "sidebar#show", as: :sidebar

      resources :articles, only: %i[index show] do
        collection do
          get :others
          get "tag/:keyword", action: :tag, as: :tag, format: false, constraints: { keyword: /[^\/]+/ }
        end
        member do
          get :similar
          get :markdown, format: false
          get :posts, action: :comments
        end
        resources :posts, only: %i[create destroy], controller: :article_comments
        resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Article" }
        resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Article" }
      end

      resources :posts, only: [] do
        resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Post" }
        resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Post" }
      end
    end
  end

  resource :push_subscription, only: %i[ create destroy ]
  resources :posts, only: [ :show, :create ] do
    resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Post" }
    resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Post" }
  end
  resources :blog_posts, only: [ :create, :edit, :update, :destroy ] do
    member do
      patch :publish
      patch :undiscard
      delete :destroy_permanently
    end
  end
  # Renders the editor for an unsaved draft (lazy creation). GET opens a blank
  # editor; POST carries an in-progress body over from the composer.
  match "blog_posts/new", to: "blog_posts#new", as: :new_blog_post, via: [ :get, :post ]
  # 홈(/)과 기사 목록·상세·태그·others 화면은 SPA 셸(web/)이 그린다. 대체된 Phlex 기사 화면은 지웠다.
  # - 홈 롤백: `root`를 `home#index`로 되돌린다(HomeController#index·Views::Home::Index는 아직 남아 있다). 단 `root`만 되돌리면 SPA 내부에서 `/`로 가는 이동(헤더 `<A>`, `is_spa_path`)은 계속 SPA 홈에 남으므로 완전한 롤백은 PR revert로 한다.
  # - 홈은 검색어가 있어도 셸이다(`search` 제약 밖).
  # - 이 블록은 아래 `resources :articles`보다 앞에 있어야 우선 매칭된다.
  # - 검색어가 있는 목록(articles#index)과 .md 응답(articles#show)은 Rails가 계속 맡는다.
  # - /articles/new는 SPA 상세보다 먼저 매칭되도록 명시한다.
  # - `id: /[^\/.]+/` 제약으로 점이 든 확장자 경로(.md·.html·.json)는 모두 `articles#show`로 보내고,
  #   `Accept: text/markdown` 헤더 요청은 람다 제약으로 `articles#show`로 넘긴다.
  # - articles 관련 라우트는 아래 `resources :articles`가 헬퍼 이름을 이미 만들므로 `as: nil`로 두고,
  #   `others_path`·`tag_path`는 이 블록만 정의하므로 `as: :others`·`as: :tag`를 유지한다.
  # - spa_page는 SpaMeta가 경로를 기사 화면 이름으로 해석하도록 넘기는 값이다.
  root "spa#show", defaults: { spa_page: "home" }
  get "articles/new", to: "articles#new", as: nil
  constraints(->(request) { request.query_parameters["search"].blank? }) do
    get "articles", to: "spa#show", format: false, defaults: { spa_page: "index" }, as: nil
  end
  # 기존 기사 상세는 확장자뿐 아니라 Accept에 따른 Markdown 협상도 지원한다.
  constraints(->(request) { request.format != Mime[:md] }) do
    get "articles/:id", to: "spa#show", format: false, constraints: { id: /[^\/.]+/ }, defaults: { spa_page: "show" }, as: nil
  end
  get "others", to: "spa#show", format: false, defaults: { spa_page: "others" }, as: :others
  get "tag/:keyword", to: "spa#show", format: false, constraints: { keyword: /[^\/]+/ }, defaults: { spa_page: "tag" }, as: :tag
  resources :articles, only: %i[index show new create] do
    resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Article" }
    resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Article" }
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # 관용 경로 /sitemap.xml → 요청 호스트의 로케일별 사이트맵 인덱스로 301 리다이렉트.
  # 사이트맵은 도메인별로 분리 생성되므로(.dev=ko, .jp=ja) 호스트에 맞는 경로로 보낸다.
  # (실제 파일은 SitemapBuilder가 public/sitemaps/<locale>/ 에 생성)
  get "sitemap.xml", to: redirect(status: 301) { |_params, request|
    "/sitemaps/#{Hosts.locale_for_host(request.host)}/sitemap.xml.gz"
  }

  # llms.txt 는 로케일(호스트)별로 다른 본문을 서빙해야 하므로 동적 라우트로 처리한다.
  # (기존 정적 public/llms.txt 는 삭제됨 — 정적 파일이 라우트보다 우선 매칭되기 때문)
  get "llms.txt"       => "home#llms",           as: :llms, defaults: { format: "text" }

  # robots.txt 도 호스트별로 자기 사이트맵만 광고해야 하므로 동적 라우트로 처리한다.
  # (기존 정적 public/robots.txt 는 삭제됨 — 정적 파일이 라우트보다 우선 매칭되기 때문)
  get "robots.txt"     => "home#robots",         as: :robots, defaults: { format: "text" }

  get "rss"            => "home#rss",            as: :rss
  get "about"          => "home#about",          as: :about
  get "privacy-policy" => "home#privacy_policy", as: :privacy_policy
  get "terms"          => "home#terms",          as: :terms

  get "social/:provider/authorize", to: "social#provider_authorize", as: :social_provider_authorize
  get "social/:provider/callback", to: "social#provider_callback", as: :social_provider_callback

  # Discord
  get "discord/oauth/callback", to: "discord#callback",  as: :discord_oauth_callback

  get "slack/oauth/callback", to: "slack#callback", as: :slack_oauth_callback
  post "slack/events", to: "slack#events", as: :slack_events

  get ":provider/install", to: "oauth#install", as: :oauth_install
  get ":provider/result", to: "oauth#result", as: :oauth_result

  # Public user profiles at /@username (also used as ActivityPub profile_url)
  # 1. 실제 요청을 처리할 내부 라우트 (컨트롤러 연결)
  get "/@:username", to: "profiles#show", as: :user_profile_base, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/followers", to: "profiles#followers", as: :user_profile_followers, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/following", to: "profiles#following", as: :user_profile_following, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/posts",    to: "profiles#posts",    as: :user_profile_posts, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/comments", to: "profiles#comments", as: :user_profile_comments, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/likes",    to: "profiles#likes",    as: :user_profile_likes, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/boosts",   to: "profiles#boosts",   as: :user_profile_boosts, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/blog", to: "profiles#blog", as: :user_profile_blog, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/blog/:slug", to: "blogs#show", as: :user_profile_blog_post, format: false, constraints: { username: /[^\/]+/ }
  # 2. 헬퍼 메서드 오버라이드 (URL 생성 로직)
  direct :user_profile do |user|
    # user 객체에서 username을 뽑아 위에서 정의한 경로로 보냅니다.
    route_for(:user_profile_base, username: (user.is_a?(Array) ? user.first : user).username)
  end

  constraints AuthenticatedConstraint.new do
    mount MissionControl::Jobs::Engine, at: "/jobs"
  end

  # Fedipub client 대체 라우트
  resources :followings, only: [ :new, :create, :destroy ] do
    collection do
      post :follow
    end
    member do
      put :accept
    end
  end

  resources :actors, only: [ :show ] do
    collection do
      get :lookup
    end
  end

  get "/feed", to: "feed#show", as: :feed

  mount Fedipub::Engine => "/"
end
