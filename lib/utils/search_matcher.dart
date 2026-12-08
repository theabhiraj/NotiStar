import 'package:flutter/material.dart';

import '../models/notification_models.dart';

class SearchToken {
  const SearchToken({
    required this.value,
    required this.negated,
    this.scope,
  });

  final String value;
  final bool negated;
  final String? scope;
}

final RegExp _prefixRegex = RegExp(
  r'^(app|pkg|from|title|body|msg|deleted):',
  caseSensitive: false,
);

List<SearchToken> parseSearchTokens(String rawQuery) {
  final tokens = <SearchToken>[];
  final input = rawQuery.trim();
  var i = 0;

  while (i < input.length) {
    while (i < input.length && input[i].trim().isEmpty) {
      i++;
    }
    if (i >= input.length) break;

    var negated = false;
    if (input[i] == '-' &&
        i + 1 < input.length &&
        input[i + 1].trim().isNotEmpty) {
      negated = true;
      i++;
    }

    String? scope;
    final rest = input.substring(i);
    final match = _prefixRegex.firstMatch(rest);
    if (match != null) {
      final rawScope = match.group(1)!.toLowerCase();
      scope = switch (rawScope) {
        'app' || 'pkg' => 'app',
        'from' || 'title' => 'title',
        'body' || 'msg' => 'body',
        'deleted' => 'deleted',
        _ => null,
      };
      i += match.group(0)!.length;
    }

    if (i >= input.length) break;
    final buffer = StringBuffer();
    if (input[i] == '"') {
      i++;
      while (i < input.length && input[i] != '"') {
        buffer.write(input[i]);
        i++;
      }
      if (i < input.length && input[i] == '"') i++;
    } else {
      while (i < input.length && input[i].trim().isNotEmpty) {
        buffer.write(input[i]);
        i++;
      }
    }

    final term = buffer.toString().trim();
    if (term.isNotEmpty) {
      tokens.add(SearchToken(value: term, negated: negated, scope: scope));
    }
  }

  return tokens;
}

List<String> extractHighlightTerms(String rawQuery) {
  final seen = <String>{};
  final terms = <String>[];
  for (final token in parseSearchTokens(rawQuery)) {
    if (token.negated) continue;
    final lower = token.value.toLowerCase();
    if (seen.add(lower)) {
      terms.add(token.value);
    }
  }
  terms.sort((a, b) => b.length.compareTo(a.length));
  return terms;
}

bool matchesNotificationRecord(
  NotificationRecord record,
  String rawQuery, {
  String searchField = 'all',
}) {
  final tokens = parseSearchTokens(rawQuery);
  if (tokens.isEmpty) return true;
  final defaultScope = searchField == 'all' ? null : searchField;

  for (final token in tokens) {
    final targetScope = token.scope ?? defaultScope;
    final needle = token.value.toLowerCase();
    final fields = _fieldsForScope(record, targetScope);
    final matched = fields.any((f) => f.toLowerCase().contains(needle));
    if (token.negated && matched) return false;
    if (!token.negated && !matched) return false;
  }
  return true;
}

List<String> _fieldsForScope(NotificationRecord r, String? scope) {
  switch (scope) {
    case 'title':
      return [
        r.title ?? '',
        r.conversationTitle ?? '',
        r.subText ?? '',
        r.displayTitle,
      ];
    case 'body':
      return [
        r.text ?? '',
        r.bigText ?? '',
        r.summaryText ?? '',
        r.deletedOriginalText ?? '',
        r.displayBody,
      ];
    case 'app':
      return [r.appName, r.packageName];
    case 'deleted':
      return [r.deletedOriginalText ?? '', r.text ?? '', r.bigText ?? ''];
    default:
      return [
        r.title ?? '',
        r.text ?? '',
        r.bigText ?? '',
        r.conversationTitle ?? '',
        r.subText ?? '',
        r.summaryText ?? '',
        r.appName,
        r.packageName,
        r.deletedOriginalText ?? '',
        r.displayTitle,
        r.displayBody,
      ];
  }
}

Widget buildHighlightedText(
  String text,
  List<String> highlightTerms, {
  TextStyle? style,
  int? maxLines,
  TextOverflow? overflow,
  required Color highlightBg,
  required Color highlightFg,
}) {
  if (text.isEmpty || highlightTerms.isEmpty) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: overflow,
      style: style,
    );
  }

  final lowerText = text.toLowerCase();
  final lowerTerms = highlightTerms
      .map((t) => t.toLowerCase())
      .where((t) => t.isNotEmpty)
      .toList();

  if (lowerTerms.isEmpty || !lowerTerms.any(lowerText.contains)) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: overflow,
      style: style,
    );
  }

  final spans = <InlineSpan>[];
  var index = 0;

  while (index < text.length) {
    int bestStart = -1;
    int bestLen = 0;
    for (final term in lowerTerms) {
      final found = lowerText.indexOf(term, index);
      if (found != -1 &&
          (bestStart == -1 ||
              found < bestStart ||
              (found == bestStart && term.length > bestLen))) {
        bestStart = found;
        bestLen = term.length;
      }
    }

    if (bestStart == -1) {
      spans.add(TextSpan(text: text.substring(index)));
      break;
    }
    if (bestStart > index) {
      spans.add(TextSpan(text: text.substring(index, bestStart)));
    }
    spans.add(
      TextSpan(
        text: text.substring(bestStart, bestStart + bestLen),
        style: TextStyle(
          backgroundColor: highlightBg,
          color: highlightFg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    index = bestStart + bestLen;
  }

  return Text.rich(
    TextSpan(style: style, children: spans),
    maxLines: maxLines,
    overflow: overflow,
  );
}
