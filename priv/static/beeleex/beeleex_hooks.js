/**
 * Beeleex LiveView JavaScript hooks.
 *
 * Ship these hooks to your LiveSocket so the Beeleex billing pages can drive the
 * client-side Stripe flow used to add a payment method.
 *
 * Usage (in your app.js):
 *
 *   import { BeeleexHooks } from "../../deps/beeleex/priv/static/beeleex/beeleex_hooks.js"
 *
 *   const liveSocket = new LiveSocket("/live", Socket, {
 *     params: { _csrf_token: csrfToken },
 *     hooks: { ...BeeleexHooks }
 *   })
 *
 * The `BeeleexStripeSetup` hook listens for a "beeleex:init_stripe" event pushed
 * by the payment-methods component, loads Stripe.js on demand, mounts a card
 * element, and on confirmation calls stripe.confirmCardSetup(). On success it
 * pushes "payment_method_added" back to the component so the list refreshes.
 */

const STRIPE_JS_URL = "https://js.stripe.com/v3";
const STRIPE_LOCALES = [
  "ar", "bg", "cs", "da", "de", "el", "en", "en-AU", "en-CA", "en-NZ", "en-GB",
  "es", "es-ES", "es-419", "et", "fi", "fil", "fr", "fr-CA", "fr-FR", "he", "hr",
  "hu", "id", "it", "it-IT", "ja", "ko", "lt", "lv", "ms", "mt", "nb", "nl", "no",
  "pl", "pt", "pt-BR", "ro", "ru", "sk", "sl", "sv", "th", "tr", "vi", "zh", "zh-HK", "zh-TW"
];

function stripeLocale(locale = "en") {
  const tag = locale.replace(/_/g, "-").toLowerCase();
  const [language] = tag.split("-");
  return STRIPE_LOCALES.find((supported) => supported.toLowerCase() === tag)
    || (STRIPE_LOCALES.includes(language) ? language : "en");
}

function cardError(error, fallback) {
  if (["card_error", "validation_error"].includes(error?.type)) {
    return error.message || fallback;
  }
  return fallback;
}

function loadStripeJs() {
  return new Promise((resolve, reject) => {
    if (window.Stripe) {
      resolve(window.Stripe);
      return;
    }

    const existing = document.querySelector(`script[src="${STRIPE_JS_URL}"]`);
    if (existing) {
      existing.addEventListener("load", () => resolve(window.Stripe));
      existing.addEventListener("error", reject);
      return;
    }

    const script = document.createElement("script");
    script.src = STRIPE_JS_URL;
    script.onload = () => resolve(window.Stripe);
    script.onerror = (error) => {
      script.remove();
      reject(error);
    };
    document.head.appendChild(script);
  });
}

function readCardStyle(container) {
  const { color, fontFamily, fontSize, fontWeight } = getComputedStyle(container);

  // Resolve CSS expressions to actual colors before passing them into Stripe's iframe.
  const swatch = document.createElement("span");
  swatch.hidden = true;
  container.appendChild(swatch);
  swatch.style.color = "var(--bx-muted, #6b7280)";
  const muted = getComputedStyle(swatch).color;
  swatch.style.color = "var(--bx-danger, #e11d48)";
  const danger = getComputedStyle(swatch).color;
  swatch.remove();

  return {
    base: {
      color,
      fontFamily,
      fontSize,
      fontWeight,
      iconColor: muted,
      "::placeholder": { color: muted }
    },
    invalid: { color: danger, iconColor: danger }
  };
}

function watchCardTheme(container, card, initialStyle) {
  let appliedStyle = JSON.stringify(initialStyle);
  const refresh = () => {
    if (!container.isConnected) return;

    const style = readCardStyle(container);
    const nextStyle = JSON.stringify(style);
    if (nextStyle === appliedStyle) return;

    card.update({ style });
    appliedStyle = nextStyle;
  };

  // A host theme can be set on the billing wrapper or any of its ancestors.
  const observer = new MutationObserver(refresh);
  for (let node = container; node; node = node.parentElement) {
    observer.observe(node, { attributes: true });
  }

  const colorScheme = window.matchMedia("(prefers-color-scheme: dark)");
  colorScheme.addEventListener("change", refresh);

  return () => {
    observer.disconnect();
    colorScheme.removeEventListener("change", refresh);
  };
}

const BeeleexStripeSetup = {
  mounted() {
    this.stripe = null;
    this.card = null;
    this.clientSecret = null;

    this.handleEvent("beeleex:init_stripe", (payload) => {
      // Only react to events targeted at this component instance.
      if (payload.target && payload.target !== `#${this.el.id}`) return;
      this.initStripe(payload);
    });
  },

  updated() {
    if (this.cardContainer && !this.el.contains(this.cardContainer)) this.unmountCard();
  },

  destroyed() {
    this.unmountCard();
  },

  unmountCard() {
    if (this.confirmButton && this.confirmHandler) {
      this.confirmButton.removeEventListener("click", this.confirmHandler);
    }
    this.confirmButton = null;
    this.confirmHandler = null;
    if (this.stopWatchingCardTheme) this.stopWatchingCardTheme();
    this.stopWatchingCardTheme = null;
    if (this.card) this.card.unmount();
    this.card = null;
    this.cardContainer = null;
  },

  async initStripe({ client_secret, publishable_key, locale, messages }) {
    this.messages = messages;
    this.clientSecret = client_secret;
    this.stripe = null;
    this.locale = stripeLocale(locale);
    this.setStatus(messages.loading);
    this.setError("");

    try {
      const Stripe = await loadStripeJs();
      if (this.messages !== messages) return;
      this.stripe = Stripe(publishable_key, { locale: this.locale });
    } catch (_error) {
      if (this.messages === messages) this.showError(messages.unavailable);
      return;
    }

    // Wait a tick so the (now visible) modal container is in the DOM.
    requestAnimationFrame(() => {
      if (this.messages === messages) this.mountCard();
    });
  },

  mountCard() {
    const container = this.el.querySelector("[data-beeleex-card-element]");
    const confirmButton = this.el.querySelector("[data-beeleex-confirm-card]");

    if (!container || !confirmButton) return;

    if (!this.stripe) {
      this.showError(this.messages.unavailable);
      return;
    }

    // Re-opening the modal creates a fresh container, so tear down any element
    // from a previous open before mounting a new one.
    this.unmountCard();

    let style;
    try {
      const elements = this.stripe.elements({ locale: this.locale });
      style = readCardStyle(container);
      this.card = elements.create("card", { style });
      this.card.mount(container);
    } catch (_error) {
      this.showError(this.messages.display_error);
      return;
    }

    this.cardContainer = container;
    this.stopWatchingCardTheme = watchCardTheme(container, this.card, style);

    this.setStatus(this.messages.ready);
    this.setError("");

    this.card.on("change", ({ error }) => {
      this.setError(error ? cardError(error, this.messages.validation_error) : "");
    });

    // Avoid stacking duplicate click handlers across re-opens.
    this.confirmButton = confirmButton;
    this.confirmHandler = () => this.confirmCard(confirmButton);
    confirmButton.addEventListener("click", this.confirmHandler);
  },

  async confirmCard(confirmButton) {
    if (!this.stripe || !this.clientSecret || !this.card) {
      this.showError(this.messages.not_ready);
      return;
    }
    const clientSecret = this.clientSecret;
    this.setStatus(confirmButton.getAttribute("data-beeleex-validating-label"));
    this.setLoading(confirmButton, true);
    this.setError("");

    let result;
    try {
      result = await this.stripe.confirmCardSetup(clientSecret, {
        payment_method: {
          card: this.card,
          // Stripe metadata values must be strings.
          metadata: { beelee: "true" }
        }
      });
    } catch (_error) {
      if (this.confirmButton !== confirmButton || this.clientSecret !== clientSecret) return;
      this.setLoading(confirmButton, false);
      this.showError(this.messages.validation_error);
      return;
    }

    if (this.confirmButton !== confirmButton || this.clientSecret !== clientSecret) return;
    this.setLoading(confirmButton, false);

    if (result.error) {
      this.showError(cardError(result.error, this.messages.validation_error));
      return;
    }

    if (result.setupIntent && result.setupIntent.status === "succeeded") {
      this.setError("");
      this.setStatus(this.messages.saving);
      // Notify the owning LiveComponent so it can refresh its list.
      this.pushEventTo(this.el, "payment_method_added", {
        payment_method: result.setupIntent.payment_method
      });
    } else {
      this.showError(this.messages.save_error);
    }
  },

  setLoading(button, loading) {
    const label = loading ? "data-beeleex-validating-label" : "data-beeleex-confirm-label";
    button.disabled = loading;
    button.textContent = button.getAttribute(label);
  },

  showError(message) {
    this.setStatus("");
    this.setError(message);
  },

  setStatus(message) {
    const node = this.el.querySelector("[data-beeleex-card-status]");
    if (node) node.textContent = message || "";
  },

  setError(message) {
    const node = this.el.querySelector("[data-beeleex-card-errors]");
    if (node) node.textContent = message || "";
  }
};

export const BeeleexHooks = { BeeleexStripeSetup };
export default BeeleexHooks;
