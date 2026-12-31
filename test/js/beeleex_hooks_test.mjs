import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const source = await readFile(new URL("../../priv/static/beeleex/beeleex_hooks.js", import.meta.url));
const { BeeleexHooks } = await import(`data:text/javascript;base64,${source.toString("base64")}`);

const messages = {
  loading: "Chargement…",
  unavailable: "Formulaire indisponible.",
  ready: "Formulaire prêt.",
  validation_error: "Impossible de valider la carte.",
  saving: "Enregistrement…",
  save_error: "Impossible d’enregistrer la carte."
};

function setup(stripe) {
  const status = {};
  const error = {};
  const container = { appendChild() {} };
  const button = {
    getAttribute(name) {
      return name === "data-beeleex-validating-label" ? "Validation…" : "Enregistrer";
    },
    addEventListener(_name, listener) { this.listener = listener; },
    removeEventListener(_name, listener) {
      assert.equal(this.listener, listener);
      this.listener = null;
    }
  };
  const nodes = {
    "[data-beeleex-card-status]": status,
    "[data-beeleex-card-errors]": error,
    "[data-beeleex-card-element]": container,
    "[data-beeleex-confirm-card]": button
  };
  const events = [];
  globalThis.window = {
    Stripe: stripe,
    matchMedia: () => ({ addEventListener() {}, removeEventListener() {} })
  };
  globalThis.document = {
    querySelector: () => null,
    createElement: () => ({ style: {}, remove() {} }),
    head: { appendChild(script) { script.onerror(new Error("network error")); } }
  };
  globalThis.getComputedStyle = (node) => node.style || {};
  globalThis.MutationObserver = class {
    observe() {}
    disconnect() {}
  };
  globalThis.requestAnimationFrame = (callback) => callback();

  const hook = {
    ...BeeleexHooks.BeeleexStripeSetup,
    el: { querySelector: (selector) => nodes[selector] },
    handleEvent() {},
    pushEventTo(_target, event, payload) { events.push([event, payload]); }
  };
  hook.mounted();

  const init = (locale) => hook.initStripe({
    client_secret: "test-secret", publishable_key: "test-key", locale, messages: { ...messages }
  });
  return { hook, init, button, status, error, events };
}

test("localizes Stripe and keeps declined cards retryable", async () => {
  const locales = [];
  const card = { mount() {}, unmount() {}, on() {} };
  let response = { error: { type: "card_error", message: "Carte refusée." } };

  const { init, button, status, error, events } = setup((_key, options) => {
    locales.push(options.locale);
    return {
      elements(options) {
        locales.push(options.locale);
        return { create: () => card };
      },
      async confirmCardSetup() { return response; }
    };
  });

  await init("fr_CA");
  assert.deepEqual(locales, ["fr-CA", "fr-CA"]);
  assert.equal(status.textContent, messages.ready);

  await button.listener();
  assert.equal(error.textContent, "Carte refusée.");
  assert.equal(button.disabled, false);
  assert.equal(button.textContent, "Enregistrer");
  assert.deepEqual(events, []);

  response = { error: { type: "api_error", message: "internal detail" } };
  await button.listener();
  assert.equal(error.textContent, messages.validation_error);

  response = { setupIntent: { status: "succeeded", payment_method: "pm_test" } };
  await button.listener();
  assert.equal(status.textContent, messages.saving);
  assert.deepEqual(events, [["payment_method_added", { payment_method: "pm_test" }]]);

  await init("und");
  assert.deepEqual(locales.slice(-2), ["en", "en"]);
  assert.equal(status.textContent, messages.ready);
});

test("uses a translated fallback when the Stripe script is unavailable", async () => {
  const { init, status, error } = setup(undefined);
  await init("fr");
  assert.equal(status.textContent, "");
  assert.equal(error.textContent, messages.unavailable);
});

test("reports a successful save even if the same form is dismissed while Stripe responds", async () => {
  let resolveConfirmation;
  const { hook, init, button, events } = setup(() => ({
    elements: () => ({ create: () => ({ mount() {}, unmount() {}, on() {} }) }),
    confirmCardSetup: () => new Promise((resolve) => { resolveConfirmation = resolve; })
  }));

  await init("fr");
  const confirmation = button.listener();
  hook.unmountCard();
  resolveConfirmation({ setupIntent: { status: "succeeded", payment_method: "pm_test" } });
  await confirmation;
  assert.deepEqual(events, [["payment_method_added", { payment_method: "pm_test" }]]);
});
