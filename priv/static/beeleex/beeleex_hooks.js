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
    script.onerror = reject;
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
    this.confirmButton = null;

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
    if (this.stopWatchingCardTheme) this.stopWatchingCardTheme();
    this.stopWatchingCardTheme = null;
    if (this.card) this.card.unmount();
    this.card = null;
    this.cardContainer = null;
  },

  async initStripe({ client_secret, publishable_key }) {
    this.setStatus("Loading secure card form...");
    this.clientSecret = client_secret;

    try {
      const Stripe = await loadStripeJs();
      this.stripe = Stripe(publishable_key);
    } catch (_error) {
      this.setError("Could not load Stripe.js");
      return;
    }

    // Wait a tick so the (now visible) modal container is in the DOM.
    requestAnimationFrame(() => this.mountCard());
  },

  mountCard() {
    const container = this.el.querySelector("[data-beeleex-card-element]");
    const confirmButton = this.el.querySelector("[data-beeleex-confirm-card]");
    this.confirmButton = confirmButton;

    if (!container || !confirmButton) return;

    if (!this.stripe) {
      this.setError("Stripe could not be initialized. Check the publishable key.");
      return;
    }

    // Re-opening the modal creates a fresh container, so tear down any element
    // from a previous open before mounting a new one.
    this.unmountCard();

    let style;
    try {
      const elements = this.stripe.elements();
      style = readCardStyle(container);
      this.card = elements.create("card", { style });
      this.card.mount(container);
    } catch (error) {
      this.setError((error && error.message) || "Could not display the card form.");
      return;
    }

    this.cardContainer = container;
    this.stopWatchingCardTheme = watchCardTheme(container, this.card, style);

    this.setStatus("Ready to save your card.");
    this.setError("");

    this.card.on("change", (event) => this.setError(event.error ? event.error.message : ""));

    // Avoid stacking duplicate click handlers across re-opens.
    if (this.confirmHandler) confirmButton.removeEventListener("click", this.confirmHandler);
    this.confirmHandler = () => this.confirmCard(confirmButton);
    confirmButton.addEventListener("click", this.confirmHandler);
  },

  async confirmCard(confirmButton) {
    this.setStatus(this.getLoadingLabel(confirmButton, "Validating card..."));
    console.log("[beeleex] confirmCard clicked", {
      hasStripe: !!this.stripe,
      hasClientSecret: !!this.clientSecret,
      clientSecret: this.clientSecret
    });

    if (!this.stripe || !this.clientSecret) {
      console.warn("[beeleex] confirmCard aborted: stripe or clientSecret missing");
      this.setStatus("Stripe is not ready. Please try again.");
      return;
    }
    this.setLoading(confirmButton, true);
    this.setError("");

    let result;
    try {
      result = await this.stripe.confirmCardSetup(this.clientSecret, {
        payment_method: {
          card: this.card,
          // Stripe metadata values must be strings.
          metadata: { beelee: "true" }
        }
      });
    } catch (error) {
      this.setLoading(confirmButton, false);
      const message = error && error.message ? error.message : "Could not validate the card.";
      console.error("[beeleex] confirmCardSetup exception:", message);
      this.setStatus(message);
      this.setError(message);
      return;
    }

    this.setLoading(confirmButton, false);

    console.log("[beeleex] confirmCardSetup result", {
      error: result.error,
      status: result.setupIntent && result.setupIntent.status,
      payment_method: result.setupIntent && result.setupIntent.payment_method
    });

    if (result.error) {
      console.error("[beeleex] confirmCardSetup error:", result.error.message);
      this.setError(result.error.message);
      this.setStatus(result.error.message || "Could not validate the card.");
      return;
    }

    if (result.setupIntent && result.setupIntent.status === "succeeded") {
      this.setError("");
      this.setStatus("Card validated. Saving payment method...");
      console.log("[beeleex] pushing payment_method_added ->", result.setupIntent.payment_method);
      // Notify the owning LiveComponent so it can refresh its list.
      this.pushEventTo(this.el, "payment_method_added", {
        payment_method: result.setupIntent.payment_method
      });
    } else {
      console.warn(
        "[beeleex] setupIntent did not succeed; status =",
        result.setupIntent && result.setupIntent.status
      );
      this.setStatus(
        result.setupIntent && result.setupIntent.status
          ? `Setup status: ${result.setupIntent.status}`
          : "Could not save the card."
      );
    }
  },

  setLoading(button, loading) {
    if (!button) return;
    const label = button.getAttribute("data-beeleex-confirm-label") || "Save card";
    const loadingLabel = button.getAttribute("data-beeleex-validating-label") || "Validating card...";

    button.disabled = !!loading;
    button.textContent = loading ? loadingLabel : label;
  },

  getLoadingLabel(button, fallback) {
    if (!button) return fallback;
    return button.getAttribute("data-beeleex-validating-label") || fallback;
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
