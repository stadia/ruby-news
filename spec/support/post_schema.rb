# frozen_string_literal: true

# PostSerializer 항목 모양. 피드·글 스레드 API가 같이 쓴다. $ref는 계약 spec(경로별 스키마만 떼어 검증)이 풀지 못해 상수로 공유한다.
module PostSchema
  PROPERTIES = {
    id: { type: :integer },
    slug: { type: :string, nullable: true },
    body: { type: :string, description: '저장 시 정제된 본문' },
    post_type: { type: :string, enum: %w[short blog comment] },
    status: { type: :string, nullable: true },
    created_at: { type: :string, format: 'date-time' },
    updated_at: { type: :string, format: 'date-time' },
    likes_count: { type: :integer },
    boosts_count: { type: :integer },
    liked: { type: :boolean },
    boosted: { type: :boolean },
    author_name: { type: :string, nullable: true },
    author_host: { type: :string, nullable: true },
    author_avatar_url: { type: :string, nullable: true },
    article_slug: { type: :string, nullable: true },
    parent_slug: { type: :string, nullable: true },
    boosted_by: { type: :string, nullable: true, description: '부스트한 사람의 표시 이름. null이면 부스트 아님, 이름이 비면 ""' },
    media_attachments: {
      type: :array,
      items: {
        type: :object,
        properties: {
          url: { type: :string },
          mediaType: { type: :string, nullable: true },
          name: { type: :string, nullable: true }
        },
        required: %w[url]
      }
    },
    title: { type: :string, nullable: true, description: '블로그 제목. 짧은 글은 null' },
    depth: { type: :integer, description: '스레드 깊이(root 0)' },
    parent_id: { type: :integer, nullable: true },
    published_at: { type: :string, format: 'date-time', nullable: true },
    permalink: { type: :string, description: '/posts/:slug 또는 /@user/blog/:slug' },
    author_username: { type: :string, nullable: true, description: '로컬 회원이면 username' },
    author_actor_path: { type: :string, nullable: true, description: '원격 작성자면 /actors/:id' },
    author_address: { type: :string, nullable: true, description: '작성자 actor 주소(@user@host)' },
    parent_author_name: { type: :string, nullable: true },
    body_html: { type: :string, description: '렌더 시점에 다시 정제한 본문(블로그는 BlogBody 규칙). SPA는 이 값을 렌더링한다.' },
    summary: { type: :string, nullable: true, description: '블로그 요약. 짧은 글은 null' },
    tags: { type: :array, items: { type: :string } },
    article: {
      type: :object, nullable: true,
      properties: { slug: { type: :string, nullable: true }, title: { type: :string, nullable: true } },
      required: %w[slug title]
    },
    children_count: { type: :integer },
    owned: { type: :boolean, description: '로그인 사용자가 작성자면 true' }
  }.freeze

  REQUIRED = %w[id body post_type created_at updated_at likes_count boosts_count liked boosted media_attachments
                title depth parent_id published_at permalink author_username author_actor_path author_address
                parent_author_name body_html summary tags article children_count owned].freeze

  ITEM = { type: :object, properties: PROPERTIES, required: REQUIRED }.freeze

  THREAD = {
    type: :object,
    properties: {
      root: ITEM,
      replies: { type: :array, items: ITEM, description: 'root를 뺀 스레드 글. [created_at, id] 순' },
      can_reply: { type: :boolean, description: 'root가 발행됐으면 true(로그인 여부는 SPA가 /account로 안다)' }
    },
    required: %w[root replies can_reply]
  }.freeze
end
