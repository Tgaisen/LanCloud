/// 内置桌面 User-Agent。
const kDefaultDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

/// 内置 Android 移动 User-Agent，供移动页面、目录列表和移动下载流程使用。
const kDefaultMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 10; Pixel 4) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

const int _maxUserAgentLength = 1024;

String effectiveUserAgent(String override, String fallback) {
  final value = override.trim();
  return value.isEmpty ? fallback : value;
}

/// 把与内置值相同的文本归一化为空，避免内置 UA 升级后旧自定义值把默认值钉死。
String normalizedUserAgentOverride(String value, String fallback) {
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed == fallback ? '' : trimmed;
}

bool isValidUserAgent(String value) {
  final trimmed = value.trim();
  return trimmed.isNotEmpty &&
      trimmed.length <= _maxUserAgentLength &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed);
}
