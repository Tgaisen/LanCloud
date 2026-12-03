import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 蓝奏云移动端个人中心把 Toast 交给 APICloud 宿主处理。
const lanzouMobileProfileToastHandler = 'lanCloudShowToast';

/// 蓝奏云移动端个人中心是 APICloud H5 套壳页。
///
/// 普通浏览器 / WebView 没有 `api` 对象；Android 上 APICloud 的 `api.js`
/// 还会让 `$api` 存储方法去调用并不存在的 `os.localStorage()`。原页面在
/// AJAX 成功回调里先 Toast、再关闭浮窗，缺少这些接口时异常会中断回调，
/// 因而一直停留在「保存中...」。这里只补齐保存流程实际依赖的最小能力。
const lanzouMobileProfileCompatibilityScript = r'''
(function () {
  if (window.__lanCloudMobileProfileCompatInstalled) return;
  window.__lanCloudMobileProfileCompatInstalled = true;

  var pendingMessages = [];

  function getBridge() {
    var bridge = window.flutter_inappwebview;
    return bridge && typeof bridge.callHandler === 'function' ? bridge : null;
  }

  function flushMessages() {
    var bridge = getBridge();
    if (!bridge) return;
    while (pendingMessages.length > 0) {
      var message = pendingMessages.shift();
      try {
        var result = bridge.callHandler('lanCloudShowToast', message);
        if (result && typeof result.catch === 'function') {
          result.catch(function () {});
        }
      } catch (ignore) {}
    }
  }

  function showToast(message) {
    if (message === null || typeof message === 'undefined') return;
    var text = String(message).replace(/^\s+|\s+$/g, '');
    if (!text) return;
    pendingMessages.push(text);
    flushMessages();
  }

  function resetSaveLabelsWhenDialogsClosed() {
    window.setTimeout(function () {
      if (!window.jQuery) return;
      var dialogs = window.jQuery('.dfod, .dfodbt, .dfodbts, .dfodpwd');
      if (dialogs.length === 0 || dialogs.filter(':visible').length === 0) {
        window.jQuery('.pwd6').text('保存');
      }
    }, 0);
  }

  window.addEventListener(
    'flutterInAppWebViewPlatformReady',
    flushMessages
  );

  var shellApi = window.api;
  if (
    !shellApi ||
    (typeof shellApi !== 'object' && typeof shellApi !== 'function')
  ) {
    shellApi = {};
    window.api = shellApi;
  }
  shellApi.toast = function (options) {
    var message =
      options && typeof options === 'object' ? options.msg : options;
    showToast(message);
    resetSaveLabelsWhenDialogsClosed();
  };

  var memoryStorage = {};
  var webStorage = null;
  try {
    webStorage = window.localStorage;
  } catch (ignore) {}

  function readStorage(key) {
    try {
      if (webStorage) return webStorage.getItem(key);
    } catch (ignore) {}
    return Object.prototype.hasOwnProperty.call(memoryStorage, key)
      ? memoryStorage[key]
      : null;
  }

  function writeStorage(key, value) {
    try {
      if (webStorage) {
        webStorage.setItem(key, value);
        return;
      }
    } catch (ignore) {}
    memoryStorage[key] = value;
  }

  function removeStorage(key) {
    try {
      if (webStorage) webStorage.removeItem(key);
    } catch (ignore) {}
    delete memoryStorage[key];
  }

  function clearStorage() {
    try {
      if (webStorage) webStorage.clear();
    } catch (ignore) {}
    memoryStorage = {};
  }

  var apiLib = window.$api;
  if (!apiLib || typeof apiLib !== 'object') {
    apiLib = {};
    window.$api = apiLib;
  }

  apiLib.getStorage = function (key) {
    var value = readStorage(String(key));
    if (value === null) return undefined;
    if (value.indexOf('obj-') === 0) {
      try {
        return JSON.parse(value.slice(4));
      } catch (ignore) {
        return undefined;
      }
    }
    if (value.indexOf('str-') === 0) return value.slice(4);
    return value;
  };

  apiLib.setStorage = function (key, value) {
    if (arguments.length !== 2) return;
    var encoded =
      value !== null && typeof value === 'object'
        ? 'obj-' + JSON.stringify(value)
        : 'str-' + String(value);
    writeStorage(String(key), encoded);
  };

  apiLib.rmStorage = function (key) {
    removeStorage(String(key));
  };

  apiLib.clearStorage = clearStorage;

  flushMessages();
})();
''';

/// 只为旧版移动端个人中心注入兼容脚本，避免影响其它蓝奏云网页。
UnmodifiableListView<UserScript>? lanzouMobileProfileUserScripts({
  required bool enabled,
}) {
  if (!enabled) return null;
  return UnmodifiableListView<UserScript>([
    UserScript(
      source: lanzouMobileProfileCompatibilityScript,
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
    ),
  ]);
}

/// 从 JS handler 参数中取出可展示的 Toast 文本。
String? lanzouMobileProfileToastMessage(List<Object?> arguments) {
  if (arguments.isEmpty) return null;
  final value = arguments.first;
  if (value is! String) return null;
  final message = value.trim();
  return message.isEmpty ? null : message;
}
