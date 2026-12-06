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

      resources :articles, only: %i[index show create] do
        collection do
          get :search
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

      resources :posts, only: %i[show create destroy] do
        resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Post" }
        resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Post" }
      end
      get "users/:username/blog/:slug", to: "user_blog_posts#show", as: :user_blog_post, format: false, constraints: { username: /[^\/]+/ }
      get "users/:username", to: "users#show", format: false, constraints: { username: /[^\/]+/ }
      get "users/:username/:tab", to: "users#activity", format: false, constraints: { username: /[^\/]+/, tab: /posts|comments|blog|boosts|likes/ }
      get "users/:username/:direction", to: "users#follows", format: false, constraints: { username: /[^\/]+/, direction: /followers|following/ }

      resources :followings, only: %i[destroy] do
        member { put :accept }
      end
    end
  end

  resource :push_subscription, only: %i[ create destroy ]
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
  # 홈(/)과 기사 목록·검색·등록·상세·태그·others, 글·블로그 상세, 프로필과 공개 탭 화면은 SPA 셸(web/)이 그린다. 대체된 Phlex 화면은 지웠으므로 롤백은 PR revert로 한다.
  # - 홈과 기사 목록은 검색어가 있어도 셸이다. 검색 결과 화면은 SPA가 그린다.
  # - 이 블록은 아래 `resources :articles`보다 앞에 있어야 우선 매칭된다.
  # - Rails에 남는 기사 화면은 .md 응답(articles#show)뿐이다. 등록은 POST /api/v1/articles가 맡는다.
  # - /articles/new는 SPA 상세보다 먼저 매칭되도록 명시한다. 셸은 로그인한 사용자에게만 응답한다(SpaController).
  # - `id: /[^\/.]+/` 제약으로 점이 든 확장자 경로(.md·.html·.json)는 모두 `articles#show`로 보내고,
  #   `Accept: text/markdown` 헤더 요청은 람다 제약으로 `articles#show`로 넘긴다.
  # - `articles_path`·`new_article_path`·`others_path`·`tag_path`·`post_path`는 이 블록이 정의한다(`as:`).
  #   `article_path`는 아래 `resources :articles`가 만들므로 상세 라우트는 `as: nil`로 둔다.
  # - spa_page는 SpaMeta가 경로를 기사 화면 이름으로 해석하도록 넘기는 값이다.
  root "spa#show", defaults: { spa_page: "home" }
  get "articles/new", to: "spa#show", format: false, defaults: { spa_page: "new" }, as: :new_article
  get "articles", to: "spa#show", format: false, defaults: { spa_page: "index" }, as: :articles
  # 기존 기사 상세는 확장자뿐 아니라 Accept에 따른 Markdown 협상도 지원한다.
  constraints(->(request) { request.format != Mime[:md] }) do
    get "articles/:id", to: "spa#show", format: false, constraints: { id: /[^\/.]+/ }, defaults: { spa_page: "show" }, as: nil
  end
  get "others", to: "spa#show", format: false, defaults: { spa_page: "others" }, as: :others
  get "tag/:keyword", to: "spa#show", format: false, constraints: { keyword: /[^\/]+/ }, defaults: { spa_page: "tag" }, as: :tag
  # 글 상세도 셸이다. Rails 글 상세는 지웠으므로 `post_path`·`post_url`은 이 라우트가 정의하고(`as: :post`),
  # `id: /[^\/.]+/` 제약으로 점이 든 경로(.json 등)는 404다. 블로그 상세는 프로필 라우트 쪽에 있다.
  get "posts/:id", to: "spa#show", format: false, constraints: { id: /[^\/.]+/ }, defaults: { spa_page: "post" }, as: :post
  # 프로필과 공개 탭도 셸이다. `/@:username`에는 tab 기본값이 없어 SpaMeta가 프로필 첫 화면과 탭을 구분한다.
  # 본인 전용 탭(followers·following·likes)과 블로그 상세는 아래 프로필 라우트 쪽에 있다(본인 전용 탭은 경로 이름이, 블로그 상세는 세그먼트 수가 달라 겹치지 않는다).
  get "/@:username", to: "spa#show", format: false, constraints: { username: /[^\/]+/ }, defaults: { spa_page: "profile" }, as: :user_profile_base
  %w[posts comments blog boosts].each do |tab|
    get "/@:username/#{tab}", to: "spa#show", format: false, constraints: { username: /[^\/]+/ }, defaults: { spa_page: "profile", tab: }, as: :"user_profile_#{tab}"
  end
  resources :articles, only: %i[show] do
    resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Article" }
    resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Article" }
  end
  resources :posts, only: %i[create] do
    resource :like, only: %i[create destroy], controller: :likes, defaults: { likeable_type: "Post" }
    resource :boost, only: %i[create destroy], controller: :boosts, defaults: { boostable_type: "Post" }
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

  # 프로필(`/@username`)과 공개 탭은 위 SPA 블록이 맡는다(fedipub의 profile_url도 `user_profile_url` → `user_profile_base`를 쓴다).
  # 본인 전용 탭(followers·following·likes)은 Rails가 그대로 렌더링한다.
  get "/@:username/followers", to: "profiles#followers", as: :user_profile_followers, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/following", to: "profiles#following", as: :user_profile_following, format: false, constraints: { username: /[^\/]+/ }
  get "/@:username/likes",    to: "profiles#likes",    as: :user_profile_likes, format: false, constraints: { username: /[^\/]+/ }
  # 블로그 상세는 SPA 셸이다(SpaController가 표기 다른 slug를 표준 URL로 301 보낸다).
  get "/@:username/blog/:slug", to: "spa#show", defaults: { spa_page: "blog_post" }, as: :user_profile_blog_post, format: false, constraints: { username: /[^\/]+/ }
  # user 객체로 프로필 경로를 만드는 헬퍼(`user_profile_path(user)` → `user_profile_base`).
  direct :user_profile do |user|
    # user 객체에서 username을 뽑아 SPA 블록에 정의된 `user_profile_base`로 보냅니다.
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
