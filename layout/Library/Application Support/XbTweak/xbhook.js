/*
 * 6x0k Space — host gate for the tweak.
 *
 * Runs at document_start in every WKWebView the host app creates. It only
 * asks the native side to inject the heavy tool when the page is actually
 * MovieStarPlanet 2, so unrelated web views (login, ads, help pages) stay
 * untouched.
 *
 * Each document run gets a fresh id; the native side uses it to re-inject
 * after reloads/navigations and to ignore the duplicate DOMContentLoaded call.
 */
(function () {
  'use strict';

  if (window.__xbTweakHost) return;
  window.__xbTweakHost = true;

  var host = String(location.hostname || '').toLowerCase();
  var isMSP = host === 'moviestarplanet2.com' || /\.moviestarplanet2\.com$/.test(host);
  if (!isMSP) return;

  var docId = String(Date.now()) + ':' + Math.random().toString(36).slice(2);

  function request() {
    try {
      window.webkit.messageHandlers.xbBridge.postMessage({ kind: 'inject', docId: docId });
    } catch (e) {
      /* UIWebView / no handler: nothing to do */
    }
  }

  // Native injection de-duplicates per document, so the extra call is
  // harmless. It only matters if the very first message was sent before the
  // message handler was ready.
  request();
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', request, { once: true });
  }
})();
