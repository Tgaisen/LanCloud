import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const String _guardPath = 'test/localization_copy_usage_guard_test.dart';
const String _exemptionMarker = '// l10n-ignore:';

void main() {
  test('Widget 测试不得硬编码当前本地化文案', () {
    final List<_LocalizedMessage> messages = _loadLocalizedMessages();
    final List<String> offenders = <String>[];
    for (final String root in <String>[
      'test',
      if (Directory('integration_test').existsSync()) 'integration_test',
    ]) {
      for (final FileSystemEntity entity in Directory(
        root,
      ).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final String path = entity.path.replaceAll(r'\', '/');
        final String source = entity.readAsStringSync();
        if (!_shouldScan(path, source)) continue;
        offenders.addAll(_findViolations(path, source, messages));
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          '以下 Widget 测试仍直接写入了当前本地化文案：\n'
          '${offenders.join('\n')}\n'
          '请改为 testL10n.<key> 或 lookupAppLocalizations(locale).<key>；'
          '确属协议数据、旧数据兼容值或纯组件合成样例时，在该行或上一行注明 '
          '`// l10n-ignore: 具体原因`。',
    );
  });

  test('守卫识别精确文案和占位符模板，并遵守带理由的豁免', () {
    final List<_LocalizedMessage> messages = <_LocalizedMessage>[
      const _LocalizedMessage(locale: 'zh', key: 'sampleAction', value: '示例动作'),
      _LocalizedMessage(
        locale: 'zh',
        key: 'selectedCount',
        value: '已选择 {count} 项',
        pattern: RegExp(r'^已选择 -?\d+ 项$'),
      ),
    ];
    const String source = r'''
void main() {
  testWidgets('示例动作', (tester) async {
    // find.text('示例动作')
    expect(find.text('示例动作'), findsOneWidget); // l10n-ignore: 合成控件标签
    // l10n-ignore: 固定样例
    expect(find.text('示例动作'), findsOneWidget);
    expect(find.text('示例' '动作'), findsOneWidget);
    expect(find.textContaining('已选择 2 项'), findsOneWidget);
    expect(find.text('已选择 $count 项'), findsOneWidget);
    expect(find.text('示例动作'), findsOneWidget); // l10n-ignore:
  });
}
''';

    final List<String> offenders = _findViolations(
      'test/fake_widget_test.dart',
      source,
      messages,
    );
    final String report = offenders.join('\n');

    expect(offenders, hasLength(3));
    expect(report, contains('test/fake_widget_test.dart:7: "示例动作"'));
    expect(report, contains('test/fake_widget_test.dart:8: "已选择 2 项"'));
    expect(report, contains('selectedCount'));
    expect(report, contains('test/fake_widget_test.dart:10: "示例动作"'));

    expect(_shouldScan('test/unit_test.dart', "test('unit', () {});"), isFalse);
    expect(
      _shouldScan(
        'test/widget_test.dart',
        "testWidgets('widget', (tester) async {});",
      ),
      isTrue,
    );
    expect(_shouldScan('test/support/ui_helper.dart', ''), isTrue);
  });
}

class _LocalizedMessage {
  const _LocalizedMessage({
    required this.locale,
    required this.key,
    required this.value,
    this.pattern,
  });

  final String locale;
  final String key;
  final String value;
  final RegExp? pattern;

  bool matches(String literal) {
    final RegExp? expression = pattern;
    return expression == null ? literal == value : expression.hasMatch(literal);
  }
}

class _StringLiteral {
  const _StringLiteral({
    required this.start,
    required this.end,
    required this.value,
    required this.interpolated,
  });

  final int start;
  final int end;
  final String value;
  final bool interpolated;
}

List<_LocalizedMessage> _loadLocalizedMessages() {
  final Map<String, Object?> zh = _readArb('lib/l10n/app_zh.arb');
  final Map<String, Object?> en = _readArb('lib/l10n/app_en.arb');
  final List<_LocalizedMessage> messages = <_LocalizedMessage>[];
  void addLocale(String locale, Map<String, Object?> entries) {
    for (final MapEntry<String, Object?> entry in entries.entries) {
      if (entry.key.startsWith('@')) continue;
      final Object? raw = entry.value;
      if (raw is! String) continue;
      if (!raw.contains('{')) {
        messages.add(
          _LocalizedMessage(locale: locale, key: entry.key, value: raw),
        );
        continue;
      }
      final RegExp? pattern = _compileTemplate(
        raw,
        zh['@${entry.key}'],
        locale,
      );
      if (pattern == null) continue;
      messages.add(
        _LocalizedMessage(
          locale: locale,
          key: entry.key,
          value: raw,
          pattern: pattern,
        ),
      );
    }
  }

  addLocale('zh', zh);
  addLocale('en', en);
  return messages;
}

Map<String, Object?> _readArb(String path) {
  final Object? decoded = jsonDecode(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw StateError('$path 不是 JSON 对象');
  }
  return decoded;
}

RegExp? _compileTemplate(String message, Object? metadata, String locale) {
  final RegExp placeholder = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)\}');
  final String fixed = message.replaceAll(placeholder, '');
  if (fixed.contains('{') || fixed.contains('}')) return null;
  final bool distinctive = locale == 'zh'
      ? RegExp(r'[\u4e00-\u9fff]').hasMatch(fixed) ||
            RegExp('[A-Za-z]{2,}').hasMatch(fixed)
      : RegExp('[A-Za-z]{2,}').hasMatch(fixed);
  if (!distinctive) return null;

  final StringBuffer buffer = StringBuffer('^');
  int cursor = 0;
  for (final RegExpMatch match in placeholder.allMatches(message)) {
    buffer.write(RegExp.escape(message.substring(cursor, match.start)));
    buffer.write(_placeholderPattern(match.group(1)!, metadata));
    cursor = match.end;
  }
  buffer
    ..write(RegExp.escape(message.substring(cursor)))
    ..write(r'$');
  return RegExp(buffer.toString(), dotAll: true);
}

String _placeholderPattern(String name, Object? metadata) {
  String type = 'String';
  if (metadata is Map<String, Object?>) {
    final Object? placeholders = metadata['placeholders'];
    if (placeholders is Map<String, Object?>) {
      final Object? spec = placeholders[name];
      if (spec is Map<String, Object?>) {
        final Object? rawType = spec['type'];
        if (rawType is String) type = rawType;
      }
    }
  }
  return switch (type) {
    'int' => r'-?\d+',
    'double' || 'num' => r'-?(?:\d+(?:\.\d+)?|\.\d+)',
    _ => r'.+?',
  };
}

bool _shouldScan(String path, String source) {
  if (path == _guardPath || path.endsWith('/l10n_test_support.dart')) {
    return false;
  }
  if (path.startsWith('integration_test/') ||
      path.startsWith('test/support/')) {
    return true;
  }
  return source.contains('testWidgets(');
}

List<String> _findViolations(
  String path,
  String source,
  List<_LocalizedMessage> messages,
) {
  final List<String> offenders = <String>[];
  for (final _StringLiteral literal in _mergeAdjacentLiterals(
    source,
    _extractStringLiterals(source),
  )) {
    if (literal.interpolated || literal.value.isEmpty) continue;
    if (_isTestDeclarationLine(source, literal.start)) continue;
    if (_hasExemption(source, literal.start)) continue;
    final List<_LocalizedMessage> matches = messages
        .where((_LocalizedMessage message) => message.matches(literal.value))
        .toList(growable: false);
    if (matches.isEmpty) continue;
    final String keys = matches
        .map((_LocalizedMessage message) => '${message.locale}:${message.key}')
        .toSet()
        .join(', ');
    final String display = literal.value
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n');
    offenders.add(
      '$path:${_lineNumberAt(source, literal.start)}: "$display" 命中当前'
      '本地化文案 [$keys]',
    );
  }
  return offenders;
}

bool _hasExemption(String source, int offset) {
  final int lineStart = offset == 0
      ? 0
      : source.lastIndexOf('\n', offset - 1) + 1;
  final int lineEnd = source.indexOf('\n', offset);
  final String line = source.substring(
    lineStart,
    lineEnd < 0 ? source.length : lineEnd,
  );
  if (_hasExemptionReason(line)) return true;
  if (lineStart == 0) return false;
  final int previousEnd = lineStart - 1;
  final int previousStart = previousEnd == 0
      ? 0
      : source.lastIndexOf('\n', previousEnd - 1) + 1;
  return _hasExemptionReason(source.substring(previousStart, previousEnd));
}

bool _hasExemptionReason(String line) {
  final int marker = line.indexOf(_exemptionMarker);
  if (marker < 0) return false;
  return line.substring(marker + _exemptionMarker.length).trim().isNotEmpty;
}

bool _isTestDeclarationLine(String source, int offset) {
  final int lineStart = source.lastIndexOf('\n', offset) + 1;
  int lineEnd = source.indexOf('\n', offset);
  if (lineEnd < 0) lineEnd = source.length;
  final String line = source.substring(lineStart, lineEnd).trimLeft();
  return line.startsWith('test(') ||
      line.startsWith('testWidgets(') ||
      line.startsWith('group(');
}

List<_StringLiteral> _mergeAdjacentLiterals(
  String source,
  List<_StringLiteral> literals,
) {
  final List<_StringLiteral> merged = <_StringLiteral>[];
  for (final _StringLiteral literal in literals) {
    if (merged.isNotEmpty &&
        !literal.interpolated &&
        !merged.last.interpolated &&
        source.substring(merged.last.end, literal.start).trim().isEmpty) {
      final _StringLiteral previous = merged.removeLast();
      merged.add(
        _StringLiteral(
          start: previous.start,
          end: literal.end,
          value: previous.value + literal.value,
          interpolated: false,
        ),
      );
      continue;
    }
    merged.add(literal);
  }
  return merged;
}

List<_StringLiteral> _extractStringLiterals(String source) {
  final List<_StringLiteral> literals = <_StringLiteral>[];
  int index = 0;
  while (index < source.length) {
    final int unit = source.codeUnitAt(index);
    final int next = index + 1 < source.length
        ? source.codeUnitAt(index + 1)
        : -1;
    if (unit == 0x2F && next == 0x2F) {
      final int end = source.indexOf('\n', index + 2);
      index = end < 0 ? source.length : end + 1;
      continue;
    }
    if (unit == 0x2F && next == 0x2A) {
      int depth = 1;
      int end = index + 2;
      while (end < source.length && depth > 0) {
        if (end + 1 < source.length &&
            source.codeUnitAt(end) == 0x2F &&
            source.codeUnitAt(end + 1) == 0x2A) {
          depth += 1;
          end += 2;
        } else if (end + 1 < source.length &&
            source.codeUnitAt(end) == 0x2A &&
            source.codeUnitAt(end + 1) == 0x2F) {
          depth -= 1;
          end += 2;
        } else {
          end += 1;
        }
      }
      index = end;
      continue;
    }

    bool raw = false;
    int quoteIndex = -1;
    if ((unit == 0x72 || unit == 0x52) &&
        (next == 0x27 || next == 0x22) &&
        (index == 0 || !_isIdentifierPart(source.codeUnitAt(index - 1)))) {
      raw = true;
      quoteIndex = index + 1;
    } else if (unit == 0x27 || unit == 0x22) {
      quoteIndex = index;
    }
    if (quoteIndex < 0) {
      index += 1;
      continue;
    }

    final int quote = source.codeUnitAt(quoteIndex);
    final bool triple =
        quoteIndex + 2 < source.length &&
        source.codeUnitAt(quoteIndex + 1) == quote &&
        source.codeUnitAt(quoteIndex + 2) == quote;
    final int delimiterLength = triple ? 3 : 1;
    int cursor = quoteIndex + delimiterLength;
    final int contentStart = cursor;
    bool closed = false;
    while (cursor < source.length) {
      if (!raw && source.codeUnitAt(cursor) == 0x5C) {
        cursor += 2;
        continue;
      }
      if (triple) {
        if (cursor + 2 < source.length &&
            source.codeUnitAt(cursor) == quote &&
            source.codeUnitAt(cursor + 1) == quote &&
            source.codeUnitAt(cursor + 2) == quote) {
          closed = true;
          break;
        }
      } else if (source.codeUnitAt(cursor) == quote) {
        closed = true;
        break;
      }
      cursor += 1;
    }

    final int contentEnd = cursor;
    final int end = closed ? cursor + delimiterLength : cursor;
    final String rawContent = source.substring(contentStart, contentEnd);
    literals.add(
      _StringLiteral(
        start: index,
        end: end,
        value: raw ? rawContent : _decodeEscapes(rawContent),
        interpolated: !raw && _containsInterpolation(rawContent),
      ),
    );
    index = end > index ? end : index + 1;
  }
  return literals;
}

bool _containsInterpolation(String raw) {
  int index = 0;
  while (index < raw.length) {
    final int unit = raw.codeUnitAt(index);
    if (unit == 0x5C) {
      index += 2;
      continue;
    }
    if (unit == 0x24) return true;
    index += 1;
  }
  return false;
}

String _decodeEscapes(String raw) {
  final StringBuffer output = StringBuffer();
  int index = 0;
  while (index < raw.length) {
    final int unit = raw.codeUnitAt(index);
    if (unit != 0x5C || index + 1 >= raw.length) {
      output.writeCharCode(unit);
      index += 1;
      continue;
    }
    index += 1;
    final int escaped = raw.codeUnitAt(index);
    index += 1;
    switch (escaped) {
      case 0x6E:
        output.write('\n');
        break;
      case 0x72:
        output.write('\r');
        break;
      case 0x74:
        output.write('\t');
        break;
      case 0x62:
        output.write('\b');
        break;
      case 0x66:
        output.write('\f');
        break;
      case 0x76:
        output.write('\v');
        break;
      case 0x78:
        if (index + 2 <= raw.length) {
          final int? value = int.tryParse(
            raw.substring(index, index + 2),
            radix: 16,
          );
          if (value != null) {
            output.writeCharCode(value);
            index += 2;
            continue;
          }
        }
        output.write('x');
        break;
      case 0x75:
        int? value;
        if (index < raw.length && raw.codeUnitAt(index) == 0x7B) {
          final int close = raw.indexOf('}', index + 1);
          if (close > index + 1) {
            value = int.tryParse(raw.substring(index + 1, close), radix: 16);
            if (value != null) index = close + 1;
          }
        } else if (index + 4 <= raw.length) {
          value = int.tryParse(raw.substring(index, index + 4), radix: 16);
          if (value != null) index += 4;
        }
        if (value != null) {
          output.writeCharCode(value);
        } else {
          output.write('u');
        }
        break;
      default:
        output.writeCharCode(escaped);
        break;
    }
  }
  return output.toString();
}

int _lineNumberAt(String source, int offset) {
  int line = 1;
  for (int index = 0; index < offset; index += 1) {
    if (source.codeUnitAt(index) == 0x0A) line += 1;
  }
  return line;
}

bool _isIdentifierPart(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    unit == 0x5F ||
    unit == 0x24;
