# frozen_string_literal: true

# rbs_inline: enabled

require 'swagger_helper'
require_relative '../support/home_recent_articles'

# API → Swagger → 커밋된 fixture → SPA 타입을 이어 검증한다.
# id, 시간, 정렬은 계약이 아니므로 키와 JSON 타입만 비교한다.
RSpec.describe 'SPA 계약 fixture 검증', type: :request do
  include HomeRecentArticles

  fixtures :articles, :users, :sites, :fedipub_actors, :tags

  let(:swagger) { YAML.safe_load_file(Rails.root.join('swagger/v1/swagger.yaml')) }

  def shape(value)
    case value
    when Hash then value.transform_values { |child| shape(child) }
    when Array then value.map { |child| shape(child) }.to_set
    else value.class.name
    end
  end

  def capture(name, path, operation: path, status: 200, headers: {}, method: :get, params: nil)
    process method, path, params:, headers: { 'Accept' => 'application/json' }.merge(headers), as: (:json if params)
    expect(response).to have_http_status(status)
    expect(response.media_type).to eq('application/json')

    schema = swagger.fetch('paths').fetch(operation).fetch(method.to_s).fetch('responses')
      .fetch(status.to_s).fetch('content').fetch('application/json').fetch('schema')
    # `$ref: #/components/...`가 풀리도록 components를 스키마 루트에 붙인다.
    schema = schema.merge('$schema' => 'http://tempuri.org/rswag/specs/extended_schema', 'components' => swagger.fetch('components'))
    body = response.parsed_body
    fixture_path = Rails.root.join('web/contract', "#{name}.json")

    expect(JSON::Validator.fully_validate(schema, body)).to be_empty
    if ENV['SPA_CONTRACT_WRITE'] == '1'
      fixture_path.write("#{JSON.pretty_generate(body)}\n")
    else
      fixture = JSON.parse(fixture_path.read)
      expect(JSON::Validator.fully_validate(schema, fixture)).to be_empty
      expect(shape(body)).to eq(shape(fixture)), "#{name}: 실제 응답과 fixture의 키 또는 타입이 다릅니다"
    end
  end

  def login_token(user)
    reset!
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  it 'web/contract 응답과 Swagger 스키마를 확인한다' do
    article = articles(:ruby_article)
    # web/tests/web.rs가 상세 헤더 발행일(11월 29일 12:00)을 단언하므로 고정한다.
    article.update_columns(summary_body: "## 성능 향상\n\nYJIT 개선", published_at: Time.zone.parse('2026-11-29 12:00'))
    vector = Array.new(3072, 0.0).tap { |v| v[0] = 1.0 }
    article.update_column(:embedding, vector)
    articles(:youtube_ruby_talk).update_columns(embedding: vector, title_ko: '유사 기사')
    # 상세 fixture에 thumbnail_url·thumbnail_card_url이 나오게 1x1 PNG를 붙인다.
    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
    article.thumbnail.attach(io: StringIO.new(png), filename: 'thumb.png', content_type: 'image/png')
    root = Post.create!(body: '<p>루트 댓글</p>', user: users(:john), article:, post_type: :comment)
    Post.create!(body: '<p>답글</p>', user: users(:jane), article:, post_type: :comment, parent: root)

    fill_home_with_recent_articles
    # 홈 대표 기사는 가장 최근 글이라 새로 만든 글 중 하나에 썸네일을 붙여 hero·card URL이 나오게 한다.
    Article.find_by!(slug: 'recent-article-0').thumbnail.attach(io: StringIO.new(png), filename: 'home.png', content_type: 'image/png')
    capture 'home', '/api/v1/home'
    capture 'articles_index', '/api/v1/articles'
    # 결과가 1건 이상이어야 suggestions가 항상 []로 모양이 고정된다.
    allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ article.id ]))
    capture 'articles_search', '/api/v1/articles/search?q=Ruby', operation: '/api/v1/articles/search'
    capture 'article_show', "/api/v1/articles/#{article.slug}", operation: '/api/v1/articles/{slug}'
    capture 'article_similar', "/api/v1/articles/#{article.slug}/similar", operation: '/api/v1/articles/{slug}/similar'
    capture 'article_posts', "/api/v1/articles/#{article.slug}/posts", operation: '/api/v1/articles/{slug}/posts'
    Post.create!(title: '발행된 긴 글', body: '<p>본문</p>', user: users(:john), post_type: :blog,
                 status: :published, published_at: Time.zone.parse('2026-11-29 12:00'), slug: 'lf-published')
    thread_root = Post.create!(body: '<p>원글</p>', user: users(:john), article:, tag_list: 'ruby')
    Post.create!(body: '<p>스레드 답글</p>', user: users(:jane), parent: thread_root)
    capture 'post_thread', "/api/v1/posts/#{thread_root.slug}", operation: '/api/v1/posts/{slug}'
    capture 'blog_thread', '/api/v1/users/john/blog/lf-published', operation: '/api/v1/users/{username}/blog/{slug}'
    capture 'profile', '/api/v1/users/john', operation: '/api/v1/users/{username}'
    # 픽스처 글이 없는 사용자로 17건을 만들어 2페이지(2건)를 받는다.
    profile_owner = users(:korean_user)
    17.times { |i| Post.create!(body: "<p>프로필 글 #{i}</p>", user: profile_owner) }
    capture 'profile_posts', "/api/v1/users/#{profile_owner.username}/posts?page=2", operation: '/api/v1/users/{username}/{tab}'
    Boost.create!(actor: profile_owner.fedipub_actor, boostable: article)
    Boost.create!(actor: profile_owner.fedipub_actor, boostable: thread_root)
    capture 'profile_boosts', "/api/v1/users/#{profile_owner.username}/boosts", operation: '/api/v1/users/{username}/{tab}'
    # 본인 전용 탭은 로그인한 본인으로 받는다.
    owner_headers = { 'Authorization' => login_token(profile_owner) }
    Like.create!(actor: profile_owner.fedipub_actor, likeable: article)
    Like.create!(actor: profile_owner.fedipub_actor, likeable: thread_root)
    capture 'profile_likes', "/api/v1/users/#{profile_owner.username}/likes", operation: '/api/v1/users/{username}/likes', headers: owner_headers
    remote = Fedipub::Actor.create!(
      federated_url: 'https://remote.example/@alice', username: 'alice', name: 'Alice', server: 'remote.example',
      inbox_url: 'https://remote.example/users/alice/inbox', outbox_url: 'https://remote.example/users/alice/outbox',
      profile_url: 'https://remote.example/@alice', actor_type: 'Person', local: false
    )
    Fedipub::Following.create!(actor: remote, target_actor: profile_owner.fedipub_actor, status: 'pending', created_at: 1.hour.ago)
    Fedipub::Following.create!(actor: users(:jane).fedipub_actor, target_actor: profile_owner.fedipub_actor, status: 'accepted', created_at: 2.hours.ago)
    capture 'profile_followers', "/api/v1/users/#{profile_owner.username}/followers", operation: '/api/v1/users/{username}/followers', headers: owner_headers
    capture 'sidebar', '/api/v1/sidebar'
    capture 'meta_article', "/api/v1/meta?path=/articles/#{article.slug}", operation: '/api/v1/meta'
    # 홈 대표 기사(recent-article-0)에 썸네일이 있어 preload_image가 채워진다.
    capture 'meta_home', '/api/v1/meta?path=/', operation: '/api/v1/meta'
    # actor가 있는 사용자라 fediverse_creator가 채워진다.
    capture 'meta_profile', '/api/v1/meta?path=/@john', operation: '/api/v1/meta'
    # id와 시각이 재생성마다 바뀌지 않게 고정한다.
    users(:john).update_columns(confirmed_at: Time.zone.parse('2026-11-29 12:00'), created_at: Time.zone.parse('2026-11-29 12:00'), updated_at: Time.zone.parse('2026-11-29 12:00'))
    capture 'account', '/api/v1/account', headers: { 'Authorization' => login_token(users(:john)) }
    # 본인 부스트로만 피드에 오른 원격 글을 넣어 boosted_by가 문자열로 나오게 한다.
    remote_note = Post.create!(body: '<p>원격 글</p>', fedipub_actor: remote, federated_url: 'https://remote.example/notes/1')
    Boost.create!(actor: users(:john).fedipub_actor, boostable: remote_note)
    capture 'feed', '/api/v1/feed', headers: { 'Authorization' => login_token(users(:john)) }
    capture 'created_post', '/api/v1/posts', method: :post, status: 201, params: { post: { body: '<p>답글</p>', parent_id: thread_root.id } },
                                             headers: { 'Authorization' => login_token(users(:john)) }
    capture 'blog_draft', '/api/v1/blog_drafts', method: :post, status: 201, params: { body: '<p>넘길 본문</p>' },
                          headers: { 'Authorization' => login_token(users(:john)) }
    # 초안·발행·휴지통에 각각 1건 이상 있어야 세 묶음의 모양이 고정된다(발행 글 lf-published는 위에서 만들었다).
    Post.create!(title: '', body: '<p>초안</p>', user: users(:john), post_type: :blog, status: :draft, slug: 'lf-draft')
    Post.create!(title: '지운 글', body: '<p>본문</p>', user: users(:john), post_type: :blog, status: :draft, slug: 'lf-trashed').discard!
    capture 'blog_posts', '/api/v1/blog_posts', headers: { 'Authorization' => login_token(users(:john)) }
    capture 'blog_post_editor', '/api/v1/blog_posts/lf-draft', operation: '/api/v1/blog_posts/{slug}', headers: { 'Authorization' => login_token(users(:john)) }
    # 세션 전용 로그인은 토큰 없이 user와 redirect_to만 준다.
    capture 'auth_login_session', '/api/v1/auth/login', method: :post, params: { user: { email: users(:john).email, password: 'password' }, session_only: true }
    # 가입 검증 실패는 messages와 필드별 fields를 함께 준다.
    capture 'auth_validation_failed', '/api/v1/auth/signup', method: :post, status: 422,
            params: { user: { username: users(:john).username, email: 'new@example.com', name: '뉴비', password: 'password123', password_confirmation: 'different' } }
    # OAuth 콜백이 세션에 남긴 가입 정보를 SPA가 읽는다.
    reset!
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: 'google_oauth2', uid: 'google-contract-1', info: { email: 'oauth-contract@example.com', name: 'Oauth Contract', email_verified: true }
    )
    allow(Configs::GoogleOauth).to receive(:configured?).and_return(true)
    get user_google_oauth2_omniauth_callback_path
    capture 'oauth_signup', '/api/v1/auth/oauth_signup'
    capture 'error_not_found', '/api/v1/articles/no-such-article', operation: '/api/v1/articles/{slug}', status: 404
    # 컨트롤러 검증 실패의 공통 봉투(render_validation_failed). 기사 등록은 fields.url을 URL 칸 아래 보인다.
    capture 'article_validation_failed', '/api/v1/articles', method: :post, status: 422,
            params: { article: { url: '' } }, headers: { 'Authorization' => login_token(users(:john)) }
  ensure
    OmniAuth.config.test_mode = false
    OmniAuth.config.mock_auth[:google_oauth2] = nil
  end
end
