# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# fedipub 0.12에서 빠진 Fedipub::Client::ActorPolicy를 옮겨 왔다(클라이언트는 fedipub-frontend 젬으로 분리).
class ActorPolicy < Fedipub::FedipubPolicy
  #: -> bool
  def lookup?
    true
  end
end
