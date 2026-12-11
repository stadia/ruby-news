# typed: true
# rbs_inline: enabled

module Madmin
  class NotificationChannelsController < Madmin::ResourceController
    def discard
      @record.discard
      redirect_to madmin_notification_channel_path(@record), notice: "채널을 폐기했습니다."
    end

    def restore
      @record.undiscard
      redirect_to madmin_notification_channel_path(@record), notice: "채널을 복원했습니다."
    end

    def allow_channel_change
      @record.allow_channel_change!
      redirect_to madmin_notification_channel_path(@record), notice: "다음 재연동 한 번에 다른 채널로 바꿀 수 있습니다."
    end
  end
end
