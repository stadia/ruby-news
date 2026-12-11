# typed: true
# rbs_inline: enabled

module Madmin
  class NotificationChannelsController < Madmin::ResourceController
    def discard
      if @record.discard
        redirect_to madmin_notification_channel_path(@record), notice: "채널을 폐기했습니다."
      else
        redirect_to madmin_notification_channel_path(@record), alert: "채널 폐기에 실패했습니다."
      end
    end

    def restore
      if @record.undiscard
        @record.revoke_channel_change! if @record.channel_change_allowed?
        redirect_to madmin_notification_channel_path(@record), notice: "채널을 복원했습니다."
      else
        redirect_to madmin_notification_channel_path(@record), alert: "채널 복원에 실패했습니다."
      end
    rescue ActiveRecord::RecordInvalid
      redirect_to madmin_notification_channel_path(@record), alert: "채널 복원 후 상태 정리에 실패했습니다."
    end

    def allow_channel_change
      if @record.discarded?
        return redirect_to madmin_notification_channel_path(@record), alert: "폐기된 채널에는 채널 교체를 허용할 수 없습니다."
      end

      @record.allow_channel_change!
      log_channel_change_flag("allowed")
      redirect_to madmin_notification_channel_path(@record), notice: "다음 재연동 한 번에 다른 채널로 바꿀 수 있습니다."
    rescue ActiveRecord::RecordInvalid
      redirect_to madmin_notification_channel_path(@record), alert: "채널 교체 허용 저장에 실패했습니다."
    end

    def revoke_channel_change
      @record.revoke_channel_change!
      log_channel_change_flag("revoked")
      redirect_to madmin_notification_channel_path(@record), notice: "채널 교체 허용을 취소했습니다."
    rescue ActiveRecord::RecordInvalid
      redirect_to madmin_notification_channel_path(@record), alert: "채널 교체 허용 취소에 실패했습니다."
    end

    private

    #: (String action) -> void
    def log_channel_change_flag(action)
      Rails.logger.info(
        "notification_channel channel_change_#{action} remote_id=#{@record.remote_id} " \
        "channel_id=#{@record.channel_id} admin_id=#{current_user&.id}"
      )
    end
  end
end
