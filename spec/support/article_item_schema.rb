# frozen_string_literal: true

# ArticleSerializer 항목 모양. 기사 목록 API와 프로필 탭 API가 같이 쓴다($ref를 쓰지 않는 까닭은 PostSchema 참고).
module ArticleItemSchema
  ITEM = {
    type: :object,
    properties: {
      slug: { type: :string },
      title: { type: :string },
      title_ko: { type: :string, nullable: true },
      display_title: { type: :string, description: '현재 로케일의 표시 제목(번역이 없으면 한국어, 그다음 원제)' },
      author_name: { type: :string, nullable: true, description: '출처 사이트 이름(사이트가 없으면 호스트)' },
      author_url: { type: :string, nullable: true, description: '출처 사이트 주소. http(s)일 때만 값이 있다' },
      url: { type: :string },
      host: { type: :string },
      is_related: { type: :boolean },
      likers_count: { type: :integer },
      posts_count: { type: :integer },
      published_at: { type: :string, format: 'date-time', nullable: true },
      created_at: { type: :string, format: 'date-time' },
      updated_at: { type: :string, format: 'date-time' },
      summary_key: { type: :array, nullable: true, items: { type: :string }, description: '현재 로케일의 핵심 항목(번역이 없으면 한국어)' },
      tags: { type: :array, items: { type: :string } },
      liked: { type: :boolean },
      boosted: { type: :boolean },
      boosts_count: { type: :integer }
    },
    required: %w[slug title display_title url host is_related likers_count posts_count created_at updated_at tags liked boosted boosts_count]
  }.freeze
end
