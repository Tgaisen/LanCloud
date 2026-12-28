import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const Map<String, String> _requiredBuilders = <String, String>{
  'TextField': 'm3eEditableTextContextMenuBuilder',
  'TextFormField': 'm3eEditableTextContextMenuBuilder',
  'SelectableText': 'm3eEditableTextContextMenuBuilder',
  'SelectionArea': 'm3eSelectableRegionContextMenuBuilder',
};

void main() {
  test('文本输入与可选组件必须接入桌面 MD3E 右键菜单', () {
    final List<String> offenders = <String>[];
    for (final FileSystemEntity entity in Directory(
      'lib',
    ).listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final String path = entity.path.replaceAll(r'\', '/');
      offenders.addAll(_findViolations(path, entity.readAsStringSync()));
    }

    expect(
      offenders,
      isEmpty,
      reason:
          '以下文本组件没有接入桌面 MD3E 右键菜单：\n${offenders.join('\n')}\n'
          '请在 lib/ui/m3e.dart 中取对应 builder，并通过 contextMenuBuilder 传入。',
    );
  });

  test('守卫忽略注释和字符串，并检查顶层参数而非嵌套组件', () {
    const String source = '''
void demo() {
  // TextField(
  const String example = 'SelectionArea(';
  SelectionArea(
    child: TextField(
      contextMenuBuilder: m3eEditableTextContextMenuBuilder,
    ),
  );
  TextField(controller: controller);
  TextFormField(
    contextMenuBuilder: m3eSelectableRegionContextMenuBuilder,
  );
}
''';

    final List<String> offenders = _findViolations(
      'lib/ui/fake_text_widgets.dart',
      source,
    );
    final String report = offenders.join('\n');

    expect(offenders, hasLength(3));
    expect(report, contains('SelectionArea(...) 缺少 contextMenuBuilder'));
    expect(report, contains('TextField(...) 缺少 contextMenuBuilder'));
    expect(report, contains('TextFormField(...) 的 contextMenuBuilder'));
    expect(report, contains('m3eSelectableRegionContextMenuBuilder'));
  });
}

List<String> _findViolations(String path, String source) {
  final String code = _maskCommentsAndStrings(source);
  final List<String> offenders = <String>[];
  for (final MapEntry<String, String> rule in _requiredBuilders.entries) {
    final RegExp pattern = RegExp(
      '\\b${RegExp.escape(rule.key)}'
      r'(?:\.[A-Za-z_][A-Za-z0-9_]*)?\s*\(',
    );
    for (final RegExpMatch match in pattern.allMatches(code)) {
      final int openParen = match.end - 1;
      final String? actual = _readTopLevelNamedArgument(
        code,
        openParen,
        'contextMenuBuilder',
      );
      if (actual == rule.value) continue;
      final int line = _lineNumberAt(source, match.start);
      offenders.add(
        actual == null
            ? '$path:$line ${rule.key}(...) 缺少 contextMenuBuilder: '
                  '${rule.value}'
            : '$path:$line ${rule.key}(...) 的 contextMenuBuilder 应使用 '
                  '${rule.value}，当前为 $actual',
      );
    }
  }
  return offenders;
}

String? _readTopLevelNamedArgument(String code, int openParen, String target) {
  int parenDepth = 0;
  int bracketDepth = 0;
  int braceDepth = 0;
  bool atArgumentStart = true;
  int index = openParen + 1;
  while (index < code.length) {
    final int unit = code.codeUnitAt(index);
    if (_isWhitespace(unit)) {
      index += 1;
      continue;
    }
    final bool topLevel =
        parenDepth == 0 && bracketDepth == 0 && braceDepth == 0;
    if (topLevel) {
      if (unit == 0x29) return null;
      if (unit == 0x2C) {
        atArgumentStart = true;
        index += 1;
        continue;
      }
      if (atArgumentStart && _isIdentifierStart(unit)) {
        int end = index + 1;
        while (end < code.length && _isIdentifierPart(code.codeUnitAt(end))) {
          end += 1;
        }
        final String name = code.substring(index, end);
        int colon = end;
        while (colon < code.length && _isWhitespace(code.codeUnitAt(colon))) {
          colon += 1;
        }
        if (colon < code.length && code.codeUnitAt(colon) == 0x3A) {
          if (name == target) {
            int valueStart = colon + 1;
            while (valueStart < code.length &&
                _isWhitespace(code.codeUnitAt(valueStart))) {
              valueStart += 1;
            }
            final int valueEnd = _topLevelValueEnd(code, valueStart);
            return code.substring(valueStart, valueEnd).trim();
          }
          atArgumentStart = false;
          index = colon + 1;
          continue;
        }
        atArgumentStart = false;
        index = end;
        continue;
      }
      atArgumentStart = false;
    }
    if (unit == 0x28) {
      parenDepth += 1;
    } else if (unit == 0x29 && parenDepth > 0) {
      parenDepth -= 1;
    } else if (unit == 0x5B) {
      bracketDepth += 1;
    } else if (unit == 0x5D && bracketDepth > 0) {
      bracketDepth -= 1;
    } else if (unit == 0x7B) {
      braceDepth += 1;
    } else if (unit == 0x7D && braceDepth > 0) {
      braceDepth -= 1;
    }
    index += 1;
  }
  return null;
}

int _topLevelValueEnd(String code, int start) {
  int parenDepth = 0;
  int bracketDepth = 0;
  int braceDepth = 0;
  for (int index = start; index < code.length; index += 1) {
    final int unit = code.codeUnitAt(index);
    final bool topLevel =
        parenDepth == 0 && bracketDepth == 0 && braceDepth == 0;
    if (topLevel && (unit == 0x2C || unit == 0x29)) return index;
    if (unit == 0x28) {
      parenDepth += 1;
    } else if (unit == 0x29 && parenDepth > 0) {
      parenDepth -= 1;
    } else if (unit == 0x5B) {
      bracketDepth += 1;
    } else if (unit == 0x5D && bracketDepth > 0) {
      bracketDepth -= 1;
    } else if (unit == 0x7B) {
      braceDepth += 1;
    } else if (unit == 0x7D && braceDepth > 0) {
      braceDepth -= 1;
    }
  }
  return code.length;
}

String _maskCommentsAndStrings(String source) {
  final List<int> units = source.codeUnits.toList(growable: false);
  void blank(int start, int end) {
    for (int index = start; index < end && index < units.length; index += 1) {
      final int unit = units[index];
      if (unit != 0x0A && unit != 0x0D) units[index] = 0x20;
    }
  }

  int index = 0;
  while (index < units.length) {
    final int unit = units[index];
    final int next = index + 1 < units.length ? units[index + 1] : -1;
    if (unit == 0x2F && next == 0x2F) {
      int end = index + 2;
      while (end < units.length && units[end] != 0x0A && units[end] != 0x0D) {
        end += 1;
      }
      blank(index, end);
      index = end;
      continue;
    }
    if (unit == 0x2F && next == 0x2A) {
      int depth = 1;
      int end = index + 2;
      while (end < units.length && depth > 0) {
        if (end + 1 < units.length &&
            units[end] == 0x2F &&
            units[end + 1] == 0x2A) {
          depth += 1;
          end += 2;
        } else if (end + 1 < units.length &&
            units[end] == 0x2A &&
            units[end + 1] == 0x2F) {
          depth -= 1;
          end += 2;
        } else {
          end += 1;
        }
      }
      blank(index, end);
      index = end;
      continue;
    }

    bool raw = false;
    int quoteIndex = -1;
    if ((unit == 0x72 || unit == 0x52) &&
        (next == 0x27 || next == 0x22) &&
        (index == 0 || !_isIdentifierPart(units[index - 1]))) {
      raw = true;
      quoteIndex = index + 1;
    } else if (unit == 0x27 || unit == 0x22) {
      quoteIndex = index;
    }
    if (quoteIndex == -1) {
      index += 1;
      continue;
    }

    final int quote = units[quoteIndex];
    final bool triple =
        quoteIndex + 2 < units.length &&
        units[quoteIndex + 1] == quote &&
        units[quoteIndex + 2] == quote;
    final int delimiterLength = triple ? 3 : 1;
    int end = quoteIndex + delimiterLength;
    while (end < units.length) {
      if (!raw && units[end] == 0x5C) {
        end += 2;
        continue;
      }
      if (triple) {
        if (end + 2 < units.length &&
            units[end] == quote &&
            units[end + 1] == quote &&
            units[end + 2] == quote) {
          end += 3;
          break;
        }
      } else if (units[end] == quote) {
        end += 1;
        break;
      } else if (units[end] == 0x0A || units[end] == 0x0D) {
        break;
      }
      end += 1;
    }
    blank(index, end);
    index = end;
  }
  return String.fromCharCodes(units);
}

int _lineNumberAt(String source, int offset) {
  int line = 1;
  for (int index = 0; index < offset; index += 1) {
    if (source.codeUnitAt(index) == 0x0A) line += 1;
  }
  return line;
}

bool _isWhitespace(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D;

bool _isIdentifierStart(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    unit == 0x5F ||
    unit == 0x24;

bool _isIdentifierPart(int unit) =>
    _isIdentifierStart(unit) || (unit >= 0x30 && unit <= 0x39);
