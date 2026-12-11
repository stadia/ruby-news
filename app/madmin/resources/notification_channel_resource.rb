# typed: true

# Slack·Discord 알림 채널(STI). 비회원 연동 이후 재연동 제한을 관리자가 푸는 화면이다(#1020).
# webhook_url은 토큰이 든 값이라 속성으로 선언하지 않는다(목록·상세·폼·검색 어디에도 나오지 않는다).
class NotificationChannelResource < Madmin::Resource
  attribute :id, form: false
  attribute :type, form: false, index: true
  attribute :name, form: false, index: true
  attribute :remote_id, form: false, index: true
  attribute :channel_name, form: false, index: true
  attribute :channel_id, form: false, index: true
  attribute :status, index: true
  attribute :channel_change_allowed?, form: false, index: true
  attribute :last_verified_at, form: false, index: true
  attribute :created_at, form: false
  attribute :updated_at, form: false
  attribute :deleted_at, form: false, index: true

  scope :kept
  scope :discarded
  scope :active

  member_action do |record|
    if record.is_a?(NotificationChannel) && record.kept?
      button_to "폐기", discard_madmin_notification_channel_path(record), method: :put,
        data: { turbo_confirm: "이 채널을 폐기하시겠습니까? 폐기한 채널은 재연동으로 되살릴 수 없습니다." }, class: "btn btn-danger"
    else
      button_to "복원", restore_madmin_notification_channel_path(record), method: :put,
        data: { turbo_confirm: "이 채널을 복원하시겠습니까? 같은 채널 재연동이 다시 허용됩니다." }, class: "btn btn-secondary"
    end
  end

  member_action do |record|
    next unless record.is_a?(NotificationChannel) && record.kept?

    if record.channel_change_allowed?
      button_to "채널 교체 허용 취소", revoke_channel_change_madmin_notification_channel_path(record), method: :put,
        data: { turbo_confirm: "채널 교체 허용을 취소하시겠습니까?" }, class: "btn btn-secondary"
    else
      button_to "채널 교체 허용", allow_channel_change_madmin_notification_channel_path(record), method: :put,
        data: { turbo_confirm: "다음 재연동 한 번에 다른 채널로 바꾸는 것을 허용하시겠습니까?" }, class: "btn btn-secondary"
    end
  end

  def self.display_name(record) = "#{record.name} ##{record.channel_name.to_s.delete_prefix("#")}"
end
