# 기사 에이전트 시스템 프롬프트

[이슈 #1321](https://github.com/stadia/ruby-news/issues/1321)

기본 시스템 지시문은 다음 두 파일에 보관한다.

- `config/prompts/article_agent.md`: 한국어 기사 생성 (`ArticleAgent`)
- `config/prompts/article_japanese_agent.md`: 한국어 기사 → 일본어 번역 (`ArticleJapaneseAgent`)

두 에이전트는 RubyLLM 2.2.3의 `inputs :system_prompt`를 사용한다. 호출별로
`system_prompt:`를 주지 않거나 `nil`을 주면 해당 Markdown 파일을 그대로 읽는다.
`String`으로 전달하면 그 **한 번의 에이전트 생성에만** 대체 시스템 지시문을 적용한다.
대체 프롬프트를 `strip`하거나 다른 인스턴스의 기본 지시문을 수정하지 않는다.
공백만 있는 문자열이나 문자열이 아닌 값은 거부한다.

## 기본 호출 (기존 코드 수정 불필요)

```ruby
# app/functions/articles/agent_runner.rb
message = ArticleAgent.new.ask(prompt)

# app/services/article_japanese_service.rb (DeepL 폴백)
message = ArticleJapaneseAgent.new.ask(japanese_prompt(article))
```

## 서비스별 프롬프트 사용 예

외부 서비스별 Markdown은 서비스 코드에서 로드하여 명시적으로 전달한다.
아래의 `config/prompts/my_service/`는 예시 경로이며 필요한 경우 직접 추가한다.

```ruby
# 별도 서비스: 한국어 요약
service_prompt = Rails.root.join("config/prompts/my_service/article_agent.md")
  .read(encoding: Encoding::UTF_8)

message = ArticleAgent.new(system_prompt: service_prompt)
  .ask(Articles::SummaryPrompt.build(article))
```

```ruby
# 별도 서비스: 일본어 번역
service_prompt = Rails.root.join("config/prompts/my_service/article_japanese_agent.md")
  .read(encoding: Encoding::UTF_8)

# translated_input은 기존 Japanese 서비스의 JSON 입력 조립과 같은 역할을 한다.
message = ArticleJapaneseAgent.new(system_prompt: service_prompt)
  .ask(translated_input)
```

각 인스턴스는 독립된 채팅을 사용하므로 서비스 A의 `system_prompt:`가 서비스 B나
다음 기본 호출에 영향을 주지 않는다. 이미 쓰고 있는 `ArticleAgentsService`,
`Articles::AgentRunner`, `ArticleJapaneseService` 호출부를 수정할 필요가 없다.

## 변경하지 않아야 할 계약

- 모델: 양쪽 모두 `gpt-6.1-terra` / OpenAI
- 도구: `SearchRelatedArticles`, `GetExistingTags`, `ValidateSlug`
- 출력: 한국어 `ArticleSchema`, 일본어 `ArticleJapaneseSchema`
- 기사 입력 조립: `Articles::SummaryPrompt` (일본어 번역 입력은 `ArticleJapaneseService`)
- `HumanMonolithAgent` 및 스킬 문서: 기존대로 유지

대체 시스템 지시문도 위 도구 및 스키마 필드 계약을 따라야 한다.
파일을 수정하면 `bin/rails test test/agents/article_prompts_test.rb
test/agents/article_agent_test.rb test/agents/agent_initialization_test.rb`로 회귀 검증한다.
SHA-256 검사는 기본 프롬프트의 공백과 마지막 개행이 우발적으로 바뀌는 일을 방지한다.
의도적으로 프롬프트를 수정하는 경우에만 스냅샷 고정값을 검토해 갱신한다.
