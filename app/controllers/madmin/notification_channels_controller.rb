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

    # 알림 채널은 Slack·Discord 연동으로만 생긴다. madmin은 목록의 생성 버튼을 readonly일 때만 숨기고
    # new 라우트가 없으면 목록이 깨지므로, 버튼은 두고 여기서 안내한다(create 라우트는 없다).
    def new
      redirect_to madmin_notification_channels_path, alert: "알림 채널은 Slack·Discord 연동으로만 만들 수 있습니다."
    end

    def restore
      # 복원과 허용 정리를 같은 행 잠금·트랜잭션에 묶어, 콜백이 "복원됐지만 허용이 남은" 상태를 보지 못하게 한다.
      restored = @record.with_lock do
        next false unless @record.undiscard

        @record.revoke_channel_change! if @record.channel_change_allowed?
        true
      end
      if restored
        redirect_to madmin_notification_channel_path(@record), notice: "채널을 복원했습니다."
      else
        redirect_to madmin_notification_channel_path(@record), alert: "채널 복원에 실패했습니다."
      end
    rescue ActiveRecord::RecordInvalid
      redirect_to madmin_notification_channel_path(@record), alert: "교체 허용 정리에 실패해 채널을 복원하지 않았습니다."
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
