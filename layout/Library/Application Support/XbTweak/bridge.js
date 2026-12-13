/*
 * 6x0k Space — chrome.* bridge shim for the WKWebView app.
 *
 * The extension scripts (seed.js, stub.js, boot.js, app.js) expect the Chrome
 * extension runtime. iOS/WKWebView has no Chrome. This shim re-implements the
 * small surface they actually use and routes it to the native side through
 * `window.webkit.messageHandlers.xbBridge`.
 *
 * Message flow:
 *   JS  -> native: webkit.messageHandlers.xbBridge.postMessage({id, kind, msg})
 *   native -> JS:  window.__xbBridgeResolve(id, result)   (response)
 *                  window.__xbBridgeDispatch(msg)         (pushed event)
 */
(function () {
  'use strict';
  if (window.__xbBridgeShim) return;
  window.__xbBridgeShim = true;

  var pending = {};    // id -> callback
  var listeners = [];  // chrome.runtime.onMessage listeners
  var seq = 0;

  function post(payload) {
    try {
      window.webkit.messageHandlers.xbBridge.postMessage(payload);
    } catch (e) {}
  }

  // native -> JS: deliver a sendMessage response
  window.__xbBridgeResolve = function (id, result) {
    var cb = pending[id];
    if (cb) {
      delete pending[id];
      try { cb(result); } catch (e) {}
    }
  };

  // native -> JS: push an event to chrome.runtime.onMessage listeners
  window.__xbBridgeDispatch = function (msg) {
    for (var i = 0; i < listeners.length; i++) {
      try { listeners[i](msg, {}, function () {}); } catch (e) {}
    }
  };

  function sendMessage(msg, cb) {
    var id = 'm' + (++seq);
    if (typeof cb === 'function') pending[id] = cb;
    post({ id: id, kind: 'sendMessage', msg: msg });
  }

  // chrome.storage shim (app.js stores settings in localStorage, but keep this
  // for safety in case any leftover code path uses chrome.storage).
  function makeStorageArea(name) {
    var KEY = '__xb_storage_' + name;
    function load() {
      try {
        var raw = localStorage.getItem(KEY);
        return raw ? JSON.parse(raw) : {};
      } catch (e) { return {}; }
    }
    function save(data) {
      try { localStorage.setItem(KEY, JSON.stringify(data)); } catch (e) {}
    }
    return {
      get: function (keys, cb) {
        var data = load(), out = {};
        if (keys == null) out = data;
        else if (typeof keys === 'string') { if (keys in data) out[keys] = data[keys]; }
        else if (Array.isArray(keys)) { keys.forEach(function (k) { if (k in data) out[k] = data[k]; }); }
        else if (typeof keys === 'object') { for (var k in keys) out[k] = (k in data) ? data[k] : keys[k]; }
        if (cb) setTimeout(function () { cb(out); }, 0);
      },
      set: function (obj, cb) {
        var data = load();
        if (obj) for (var k in obj) data[k] = obj[k];
        save(data);
        if (cb) setTimeout(cb, 0);
      },
      remove: function (keys, cb) {
        var data = load();
        var arr = Array.isArray(keys) ? keys : [keys];
        arr.forEach(function (k) { delete data[k]; });
        save(data);
        if (cb) setTimeout(cb, 0);
      },
      clear: function (cb) {
        try { localStorage.removeItem(KEY); } catch (e) {}
        if (cb) setTimeout(cb, 0);
      }
    };
  }

  function noop() {}

  var chrome = {
    runtime: {
      id: 'xbspace-webview',
      lastError: undefined,
      getURL: function (path) {
        return 'xb-resource://' + String(path || '').replace(/^\/+/, '');
      },
      sendMessage: sendMessage,
      onMessage: { addListener: function (fn) { if (typeof fn === 'function') listeners.push(fn); } },
      onInstalled: { addListener: noop },
      onStartup: { addListener: noop }
    },
    storage: {
      local: makeStorageArea('local'),
      sync: makeStorageArea('sync'),
      onChanged: { addListener: noop }
    },
    tabs: {
      query: function (q, cb) { if (cb) cb([]); },
      sendMessage: function () { if (arguments[2]) arguments[2](); }
    },
    alarms: { create: noop, clear: noop, onAlarm: { addListener: noop } },
    scripting: { executeScript: noop, registerContentScripts: noop, unregisterContentScripts: noop },
    action: { onClicked: { addListener: noop } },
    debugger: { attach: noop, detach: noop, sendCommand: noop, onDetach: { addListener: noop } }
  };

  Object.defineProperty(window, 'chrome', { value: chrome, configurable: true, writable: true });
})();
