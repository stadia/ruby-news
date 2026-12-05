# typed: true
# frozen_string_literal: true

class Components::Layout::StructuredData < Components::Base
  def view_template
    render_schema_org
  end

  private

  def render_schema_org
    assigns = view_context.assigns
    news_article = assigns["news_article"]
    breadcrumbs = assigns["breadcrumbs"]
    raw(news_article.to_s) if news_article
    raw(breadcrumbs.to_s) if breadcrumbs
  end
end
