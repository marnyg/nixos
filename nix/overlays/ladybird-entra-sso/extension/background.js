// Entra device SSO for Ladybird.
//
// Before a page or frame load goes out to a Microsoft Entra sign-in host,
// ask the native host for the device's sign-in headers
// (x-ms-RefreshTokenCredential, x-ms-DeviceCredential) and attach them, so
// that Entra sees the managed device and signs in without a prompt.
//
// ENTRA_SSO_URLS and ENTRA_SSO_NATIVE_HOST come from config.js, which the
// nix build writes (nix/overlays/ladybird-entra-sso/default.nix).

"use strict";

const api = typeof browser === "undefined" ? chrome : browser;

async function addSignInHeaders(details) {
  // As Firefox: never in private browsing.
  if (details.incognito) return {};

  let reply;
  try {
    reply = await api.runtime.sendNativeMessage(ENTRA_SSO_NATIVE_HOST, {
      method: "get_sso_cookies",
      url: details.url,
    });
  } catch (error) {
    console.warn("entra-sso: native host failed:", error);
    return {};
  }
  if (
    !reply ||
    reply.ok !== true ||
    typeof reply.headers !== "object" ||
    reply.headers === null
  ) {
    console.warn("entra-sso: no sign-in headers:", reply && reply.error);
    return {};
  }

  const added = Object.entries(reply.headers).filter(
    ([, value]) => typeof value === "string",
  );
  const replaced = new Set(added.map(([name]) => name.toLowerCase()));
  const requestHeaders = (details.requestHeaders || []).filter(
    (header) => !replaced.has(header.name.toLowerCase()),
  );
  for (const [name, value] of added) requestHeaders.push({ name, value });
  return { requestHeaders };
}

api.webRequest.onBeforeSendHeaders.addListener(
  addSignInHeaders,
  // As Firefox: top-level loads and iframes only.
  { urls: ENTRA_SSO_URLS, types: ["main_frame", "sub_frame"] },
  ["blocking", "requestHeaders"],
);
