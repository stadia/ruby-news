import { Controller } from "@hotwired/stimulus";

// 저장소 쓰기가 차단된 환경에서도 같은 문서 내 Turbo 이동 사이에 닫기 시각을 유지한다.
let memoryDismissedAt = null;

export default class extends Controller {
  static targets = ["modal"];

  static values = {
    publicKey: String,
    subscriptionUrl: String,
    serviceWorkerPath: String,
    cooldownHours: Number,
  };

  async connect() {
    if (!this.supported) return;

    this.registration = await navigator.serviceWorker.register(
      this.serviceWorkerPathValue,
    );

    if (Notification.permission === "denied") {
      await this.removeSubscription(this.registration);
      return;
    }

    const subscription = await this.registration.pushManager.getSubscription();
    if (subscription) {
      await this.saveSubscription(subscription);
      this.hidePrompt();
      return;
    }

    if (!this.shouldPrompt()) return;
    this.showPrompt();
  }

  async enable(event) {
    event.preventDefault();

    const permission =
      Notification.permission === "granted"
        ? "granted"
        : await Notification.requestPermission();
    if (permission !== "granted") {
      this.dismiss();
      return;
    }

    const subscription = await this.ensureSubscription(this.registration);
    await this.saveSubscription(subscription);
    this.hidePrompt();
    this.clearDismissedAt();
  }

  dismiss(event) {
    if (event) event.preventDefault();

    this.rememberDismissedAt();
    this.hidePrompt();
  }

  get supported() {
    return (
      "serviceWorker" in navigator &&
      "PushManager" in window &&
      "Notification" in window
    );
  }

  async saveSubscription(subscription) {
    await fetch(this.subscriptionUrlValue, {
      method: "POST",
      headers: this.headers,
      body: JSON.stringify({
        push_subscription: {
          endpoint: subscription.endpoint,
          p256dh: this.encodeKey(subscription, "p256dh"),
          auth: this.encodeKey(subscription, "auth"),
          expiration_time: subscription.expirationTime,
        },
      }),
    });
  }

  async removeSubscription(registration) {
    const subscription = await registration.pushManager.getSubscription();
    if (!subscription) return;

    await fetch(this.subscriptionUrlValue, {
      method: "DELETE",
      headers: this.headers,
      body: JSON.stringify({ endpoint: subscription.endpoint }),
    });

    await subscription.unsubscribe();
  }

  async ensureSubscription(registration) {
    const options = {
      userVisibleOnly: true,
      applicationServerKey: this.urlBase64ToUint8Array(this.publicKeyValue),
    };

    try {
      return await registration.pushManager.subscribe(options);
    } catch (error) {
      if (error.name !== "InvalidStateError") throw error;

      const current = await registration.pushManager.getSubscription();
      if (current) await current.unsubscribe();

      return registration.pushManager.subscribe(options);
    }
  }

  shouldPrompt() {
    const dismissedAt = this.dismissedAt;
    if (!dismissedAt) return true;

    const elapsedMs = Date.now() - dismissedAt;
    const cooldownMs = this.cooldownHours * 60 * 60 * 1000;

    return elapsedMs > cooldownMs;
  }

  showPrompt() {
    if (!this.hasModalTarget) return;
    this.modalTarget.classList.remove("hidden");
  }

  hidePrompt() {
    if (!this.hasModalTarget) return;
    this.modalTarget.classList.add("hidden");
  }

  rememberDismissedAt() {
    const now = Date.now();
    try {
      localStorage.setItem(this.dismissedAtKey, String(now));
      memoryDismissedAt = null;
    } catch {
      memoryDismissedAt = now;
    }
  }

  clearDismissedAt() {
    memoryDismissedAt = null;
    try {
      localStorage.removeItem(this.dismissedAtKey);
    } catch {
      // 저장소 접근이 차단돼도 구독 완료 후 처리를 중단하지 않는다.
    }
  }

  get dismissedAt() {
    if (memoryDismissedAt !== null) return memoryDismissedAt;

    let raw = null;
    try {
      raw = localStorage.getItem(this.dismissedAtKey);
    } catch {
      return null;
    }
    if (!raw) return null;

    const value = Number(raw);
    return Number.isFinite(value) ? value : null;
  }

  get dismissedAtKey() {
    return "push_notifications_dismissed_at";
  }

  get cooldownHours() {
    return this.hasCooldownHoursValue ? this.cooldownHoursValue : 1;
  }

  encodeKey(subscription, keyName) {
    const key = subscription.getKey(keyName);
    if (!key) return "";

    return btoa(String.fromCharCode.apply(null, new Uint8Array(key)));
  }

  get headers() {
    return {
      "Content-Type": "application/json",
      "X-CSRF-Token": this.csrfToken,
    };
  }

  get csrfToken() {
    const token = document.querySelector("meta[name='csrf-token']");
    return token ? token.content : "";
  }

  urlBase64ToUint8Array(base64String) {
    const padding = "=".repeat((4 - (base64String.length % 4)) % 4);
    const base64 = (base64String + padding)
      .replace(/-/g, "+")
      .replace(/_/g, "/");
    const rawData = atob(base64);

    return Uint8Array.from(rawData, (char) => char.charCodeAt(0));
  }
}
