import { REFER_METHOD } from "./protocol.ts";

const MAX_LABEL_LENGTH = 120;
const MAX_TEXT_LENGTH = 8000;

export function installReferBridge() {
  let activeClick = null;
  let usedClick = null;

  window.addEventListener(
    "click",
    (event) => {
      if (!event.isTrusted) return;
      activeClick = event;
      setTimeout(() => {
        if (activeClick === event) activeClick = null;
      }, 0);
    },
    true,
  );
  window.addEventListener("click", (event) => {
    if (activeClick === event) activeClick = null;
  });

  function refer(input) {
    if (!activeClick || activeClick === usedClick) return false;
    if (window.parent === window && !window.ReactNativeWebView) return false;
    if (typeof input !== "object" || input === null) return false;

    if (input.label !== undefined && typeof input.label !== "string") return false;
    if (input.text !== undefined && typeof input.text !== "string") return false;

    const rawLabel = typeof input.label === "string" ? input.label.trim() : "";
    const rawText = typeof input.text === "string" ? input.text.trim() : "";
    let serializedData = "";
    if (input.data !== undefined) {
      try {
        const json = JSON.stringify(input.data);
        if (typeof json !== "string") return false;
        serializedData = json;
      } catch {
        return false;
      }
    }

    const label = rawLabel ? rawLabel.slice(0, MAX_LABEL_LENGTH) : undefined;
    const text =
      rawText && serializedData
        ? `${rawText}\n${serializedData}`
        : rawText || serializedData || label || "";

    if (!text || text.length > MAX_TEXT_LENGTH) return false;

    usedClick = activeClick;
    const message = {
      jsonrpc: "2.0",
      method: REFER_METHOD,
      params: label !== undefined ? { label, text } : { text },
    };
    if (window.parent !== window) {
      window.parent.postMessage(message, "*");
    } else {
      // oxlint-disable-next-line unicorn/require-post-message-target-origin -- React Native accepts a single serialized message.
      window.ReactNativeWebView.postMessage(JSON.stringify(message));
    }
    return true;
  }

  try {
    Object.defineProperty(window, "t3", {
      value: Object.freeze({ refer }),
      configurable: false,
      writable: false,
    });
  } catch {
    // Ignore if the page already defined a non-configurable window.t3.
  }
}
