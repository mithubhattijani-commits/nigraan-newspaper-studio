/// Offline Urdu text intelligence for Nigraan Newspaper Studio.
///
/// Pure Dart (no Flutter, no network): Urdu-aware find & replace with
/// script normalization, word/character/sentence counting, a
/// SymSpell-style spell checker with a built-in common-Urdu wordlist
/// plus a personal dictionary, extractive TextRank/TF-IDF summary,
/// extractive headline/sub-headline suggestions (never invents facts —
/// every suggestion is a clause copied from the article), and
/// auto-layout helpers (headline auto-fit, column balancing by DP,
/// overflow ladder).
library;

import 'dart:math' as math;

// ---------------------------------------------------------------------------
// Character classification helpers
// ---------------------------------------------------------------------------

/// True for Urdu/Arabic-script letters, Latin letters and combining marks
/// that belong inside a word.
bool isWordRune(int rune) {
  if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
    return true; // Latin
  }
  if (rune >= 0x30 && rune <= 0x39) return true; // ASCII digits
  if (rune >= 0x660 && rune <= 0x669) return true; // Arabic-Indic digits
  if (rune >= 0x6F0 && rune <= 0x6F9) return true; // Urdu digits
  if (rune >= 0x621 && rune <= 0x64A) return true; // Arabic letters
  if (rune >= 0x64B && rune <= 0x65F) return true; // diacritics
  if (rune >= 0x66E && rune <= 0x6D3) return true; // Urdu extensions
  if (rune >= 0x6FA && rune <= 0x6FC) return true;
  if (rune == 0x6FF || rune == 0x670) return true;
  if (rune == 0x200C) return true; // ZWNJ inside a word
  return false;
}

/// True if [rune] is an Urdu/Arabic-script letter (not a digit/mark).
bool isUrduLetterRune(int rune) {
  if (rune >= 0x621 && rune <= 0x64A && rune != 0x640) return true;
  if (rune >= 0x66E && rune <= 0x6D3) {
    // Exclude digits (06F0–06F9), punctuation (06D4 full stop etc.).
    if (rune >= 0x6F0 && rune <= 0x6F9) return false;
    if (rune >= 0x6D4) return false;
    return true;
  }
  return rune >= 0x6FA && rune <= 0x6FC || rune == 0x6FF;
}

bool _isDigitRune(int rune) =>
    (rune >= 0x30 && rune <= 0x39) ||
    (rune >= 0x660 && rune <= 0x669) ||
    (rune >= 0x6F0 && rune <= 0x6F9);

int _codeUnitLength(int rune) => rune > 0xFFFF ? 2 : 1;

// ---------------------------------------------------------------------------
// Urdu normalization
// ---------------------------------------------------------------------------

/// Single-rune foldings applied by [normalizeUrdu]. Arabic-script
/// variants typed on Arabic keyboards fold to the Urdu forms, so
/// كتاب / كتاب-style spellings match کتاب.
const Map<int, int> _foldMap = {
  0x0643: 0x06A9, // ك Arabic kaf -> ک Urdu kaf
  0x064A: 0x06CC, // ي Arabic yeh -> ی Urdu yeh
  0x0649: 0x06CC, // ى alef maksura -> ی
  0x0647: 0x06C1, // ه Arabic heh -> ہ Urdu heh goal
  0x0629: 0x06C1, // ة teh marbuta -> ہ
  0x06C0: 0x06C1, // ۀ heh with hamza -> ہ
  0x0622: 0x0627, // آ alef madda -> ا
  0x0623: 0x0627, // أ alef hamza above -> ا
  0x0625: 0x0627, // إ alef hamza below -> ا
  0x0671: 0x0627, // ٱ alef wasla -> ا
  0x0624: 0x0648, // ؤ waw hamza -> و
  0x06D3: 0x06D2, // ۓ yeh barree hamza -> ے
  0x00A0: 0x20, // NBSP -> space
};

bool _isStrippedMark(int rune) =>
    (rune >= 0x64B && rune <= 0x652) || // tanwin / harakat / shadda / sukun
    rune == 0x654 || // hamza above
    rune == 0x655 || // hamza below
    rune == 0x670 || // superscript alef
    rune == 0x640 || // tatweel (kashida)
    rune == 0x200C || // ZWNJ
    rune == 0x200D; // ZWJ

class _Normalized {
  _Normalized(this.text, this.indexMap);

  /// Normalized text.
  final String text;

  /// For every code unit of [text], the code-unit index in the
  /// original string it came from. Lets match positions be reported
  /// against the original (un-normalized) text.
  final List<int> indexMap;
}

_Normalized _normalizeWithMap(
  String input, {
  bool stripDiacritics = true,
  bool foldDigits = true,
  bool caseSensitive = false,
}) {
  final buffer = StringBuffer();
  final map = <int>[];
  var originalIndex = 0;
  for (final rune in input.runes) {
    final width = _codeUnitLength(rune);
    if (!(stripDiacritics && _isStrippedMark(rune))) {
      var out = _foldMap[rune] ?? rune;
      if (out >= 0x2000 && out <= 0x200A) out = 0x20; // exotic spaces
      if (foldDigits && out >= 0x660 && out <= 0x669) out = 0x30 + out - 0x660;
      if (foldDigits && out >= 0x6F0 && out <= 0x6F9) out = 0x30 + out - 0x6F0;
      var piece = String.fromCharCode(out);
      if (!caseSensitive) piece = piece.toLowerCase();
      buffer.write(piece);
      for (var i = 0; i < piece.length; i++) {
        map.add(originalIndex);
      }
    }
    originalIndex += width;
  }
  return _Normalized(buffer.toString(), map);
}

/// Normalizes Urdu/Arabic-script text for matching and comparison:
/// Arabic ك ي ه ة fold to Urdu ک ی ہ, alef variants fold to ا,
/// diacritics/tatweel/ZWNJ are stripped, Arabic-Indic and Urdu digits
/// fold to ASCII digits, Latin is lower-cased.
String normalizeUrdu(
  String input, {
  bool stripDiacritics = true,
  bool foldDigits = true,
}) => _normalizeWithMap(
  input,
  stripDiacritics: stripDiacritics,
  foldDigits: foldDigits,
).text;

// ---------------------------------------------------------------------------
// Tokenization / sentence splitting
// ---------------------------------------------------------------------------

/// A word token with its position in the original text.
/// [start]/[end] are Dart string (UTF-16 code unit) indices, so
/// `text.substring(token.start, token.end) == token.word`.
class WordToken {
  const WordToken(this.word, this.start, this.end);

  final String word;
  final int start;
  final int end;

  @override
  String toString() => 'WordToken($word, $start, $end)';
}

/// Splits [text] into word tokens (letters/digits; Urdu punctuation
/// ، ۔ ؟ ؛ and whitespace act as separators).
List<WordToken> tokenizeWords(String text) {
  final tokens = <WordToken>[];
  final runes = text.runes.toList();
  var codeUnitIndex = 0;
  var i = 0;
  final offsets = <int>[];
  for (final rune in runes) {
    offsets.add(codeUnitIndex);
    codeUnitIndex += _codeUnitLength(rune);
  }
  while (i < runes.length) {
    if (!isWordRune(runes[i]) || runes[i] == 0x200C) {
      i++;
      continue;
    }
    final startRune = i;
    while (i < runes.length && isWordRune(runes[i])) {
      i++;
    }
    // Trim trailing ZWNJ / diacritics from the token.
    var endRune = i;
    while (endRune > startRune &&
        (runes[endRune - 1] == 0x200C ||
            (runes[endRune - 1] >= 0x64B && runes[endRune - 1] <= 0x65F))) {
      endRune--;
    }
    if (endRune <= startRune) continue;
    final start = offsets[startRune];
    final end = endRune < runes.length ? offsets[endRune] : text.length;
    tokens.add(WordToken(text.substring(start, end), start, end));
  }
  return tokens;
}

const Set<int> _sentenceEnders = {
  0x06D4, // ۔ Urdu full stop
  0x061F, // ؟ Arabic question mark
  0x0021, // !
  0x002E, // .
  0x003F, // ?
  0x2026, // …
};

/// Splits [text] into sentences on Urdu/Latin terminators (۔ ؟ ! . ? …).
/// A '.' between digits (decimal) does not end a sentence. Returned
/// sentences are trimmed and keep their terminator.
List<String> splitSentences(String text) {
  final sentences = <String>[];
  final runes = text.runes.toList();
  var start = 0; // rune index
  void emit(int endExclusive) {
    final piece = String.fromCharCodes(runes.sublist(start, endExclusive))
        .trim();
    if (piece.isNotEmpty && tokenizeWords(piece).isNotEmpty) {
      sentences.add(piece);
    }
  }

  for (var i = 0; i < runes.length; i++) {
    final rune = runes[i];
    if (!_sentenceEnders.contains(rune)) continue;
    if (rune == 0x2E &&
        i > 0 &&
        i + 1 < runes.length &&
        _isDigitRune(runes[i - 1]) &&
        _isDigitRune(runes[i + 1])) {
      continue; // decimal point
    }
    // Absorb a run of terminators (e.g. "..." or "؟!") into one ending.
    var j = i;
    while (j + 1 < runes.length && _sentenceEnders.contains(runes[j + 1])) {
      j++;
    }
    emit(j + 1);
    start = j + 1;
    i = j;
  }
  if (start < runes.length) emit(runes.length);
  return sentences;
}

// ---------------------------------------------------------------------------
// Find & replace
// ---------------------------------------------------------------------------

/// One match of a search query. [start]/[end] index the ORIGINAL text.
class TextMatch {
  const TextMatch(this.start, this.end, this.matchedText);

  final int start;
  final int end;

  /// The exact substring of the original text that matched (it may use
  /// Arabic-script variants even when the query used Urdu forms).
  final String matchedText;

  @override
  String toString() => 'TextMatch($start, $end, $matchedText)';
}

/// Finds every non-overlapping occurrence of [query] in [text].
///
/// With [normalize] (default) matching is Urdu-normalization aware:
/// searching کتاب finds كتاب, searching 123 finds ۱۲۳, diacritics in
/// the text are ignored. Positions always refer to the original text.
List<TextMatch> findAll(
  String text,
  String query, {
  bool normalize = true,
  bool caseSensitive = false,
  bool wholeWord = false,
}) {
  if (text.isEmpty || query.isEmpty) return const [];
  final haystack = normalize
      ? _normalizeWithMap(text, caseSensitive: caseSensitive)
      : _Normalized(caseSensitive ? text : text.toLowerCase(), [
          for (var i = 0; i < text.length; i++) i,
        ]);
  final needle = normalize
      ? _normalizeWithMap(query, caseSensitive: caseSensitive).text
      : (caseSensitive ? query : query.toLowerCase());
  if (needle.isEmpty) return const [];

  final matches = <TextMatch>[];
  var from = 0;
  while (from <= haystack.text.length - needle.length) {
    final found = haystack.text.indexOf(needle, from);
    if (found < 0) break;
    final start = haystack.indexMap[found];
    final lastOriginal = haystack.indexMap[found + needle.length - 1];
    // End = just after the original rune the last matched unit came
    // from, extended over any stripped marks that followed it.
    var end = lastOriginal + _runeWidthAt(text, lastOriginal);
    while (end < text.length) {
      final rune = _runeAt(text, end);
      if (!_isStrippedMark(rune)) break;
      end += _codeUnitLength(rune);
    }
    if (!wholeWord || _isWholeWordAt(text, start, end)) {
      matches.add(TextMatch(start, end, text.substring(start, end)));
      from = found + needle.length;
    } else {
      from = found + 1;
    }
  }
  return matches;
}

int _runeAt(String text, int index) {
  final unit = text.codeUnitAt(index);
  if (unit >= 0xD800 && unit <= 0xDBFF && index + 1 < text.length) {
    final low = text.codeUnitAt(index + 1);
    if (low >= 0xDC00 && low <= 0xDFFF) {
      return 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
    }
  }
  return unit;
}

int _runeWidthAt(String text, int index) =>
    _codeUnitLength(_runeAt(text, index));

bool _isWholeWordAt(String text, int start, int end) {
  if (start > 0) {
    // Rune before start (BMP assumption is safe for Urdu/Latin here;
    // a surrogate low half is never a word rune).
    final before = text.codeUnitAt(start - 1);
    if (isWordRune(before) && before != 0x200C) return false;
  }
  if (end < text.length) {
    final after = _runeAt(text, end);
    if (isWordRune(after) && after != 0x200C) return false;
  }
  return true;
}

/// Result of [findAndReplace].
class ReplaceResult {
  const ReplaceResult(this.text, this.count, this.matches);

  /// Text after replacement.
  final String text;

  /// How many replacements were made.
  final int count;

  /// The matches that were replaced (positions in the original text).
  final List<TextMatch> matches;
}

/// Replaces every match of [query] in [text] with [replacement],
/// using the same matching rules as [findAll].
ReplaceResult findAndReplace(
  String text,
  String query,
  String replacement, {
  bool normalize = true,
  bool caseSensitive = false,
  bool wholeWord = false,
}) {
  final matches = findAll(
    text,
    query,
    normalize: normalize,
    caseSensitive: caseSensitive,
    wholeWord: wholeWord,
  );
  if (matches.isEmpty) return ReplaceResult(text, 0, matches);
  final buffer = StringBuffer();
  var cursor = 0;
  for (final match in matches) {
    buffer
      ..write(text.substring(cursor, match.start))
      ..write(replacement);
    cursor = match.end;
  }
  buffer.write(text.substring(cursor));
  return ReplaceResult(buffer.toString(), matches.length, matches);
}

// ---------------------------------------------------------------------------
// Counting
// ---------------------------------------------------------------------------

/// Urdu-aware counts for a piece of text.
class TextCounts {
  const TextCounts({
    required this.words,
    required this.characters,
    required this.charactersNoSpaces,
    required this.sentences,
    required this.paragraphs,
    required this.lines,
    required this.urduWords,
  });

  final int words;

  /// Rune count including spaces.
  final int characters;

  /// Rune count excluding whitespace.
  final int charactersNoSpaces;
  final int sentences;
  final int paragraphs;
  final int lines;

  /// Words containing at least one Urdu/Arabic-script letter.
  final int urduWords;

  double get averageWordsPerSentence => sentences == 0 ? 0 : words / sentences;

  /// Rough reading time at ~150 Urdu words per minute.
  double get readingTimeMinutes => words / 150;

  @override
  String toString() =>
      'TextCounts(words: $words, chars: $characters, '
      'sentences: $sentences, paragraphs: $paragraphs)';
}

/// Counts words, characters, sentences, paragraphs and lines.
/// Urdu punctuation (، ۔ ؟ ؛) separates words/sentences correctly and
/// ZWNJ-joined forms count as one word.
TextCounts countText(String text) {
  final tokens = tokenizeWords(text);
  var noSpaces = 0;
  for (final rune in text.runes) {
    if (rune != 0x20 && rune != 0x09 && rune != 0x0A && rune != 0x0D) {
      noSpaces++;
    }
  }
  final paragraphs = text
      .split(RegExp(r'\n\s*\n'))
      .where((p) => p.trim().isNotEmpty)
      .length;
  final lines = text.isEmpty ? 0 : '\n'.allMatches(text).length + 1;
  final urduWords = tokens
      .where((t) => t.word.runes.any(isUrduLetterRune))
      .length;
  return TextCounts(
    words: tokens.length,
    characters: text.runes.length,
    charactersNoSpaces: noSpaces,
    sentences: splitSentences(text).length,
    paragraphs: paragraphs,
    lines: lines,
    urduWords: urduWords,
  );
}

// ---------------------------------------------------------------------------
// Spell checker (SymSpell-style delete index)
// ---------------------------------------------------------------------------

/// One spelling suggestion.
class SpellSuggestion {
  const SpellSuggestion(this.word, this.distance);

  final String word;

  /// Edit distance (Levenshtein with transposition) from the input.
  final int distance;

  @override
  String toString() => 'SpellSuggestion($word, $distance)';
}

/// A misspelled word occurrence in checked text.
class SpellIssue {
  const SpellIssue(this.word, this.start, this.end, this.suggestions);

  final String word;
  final int start;
  final int end;
  final List<SpellSuggestion> suggestions;

  @override
  String toString() => 'SpellIssue($word, $start, $end, $suggestions)';
}

/// Offline Urdu spell checker.
///
/// Lookup uses a SymSpell-style delete index: every dictionary word is
/// indexed under all strings obtained by deleting up to
/// [maxEditDistance] characters; a query generates its own deletes and
/// intersects, then candidates are verified with a true edit-distance
/// computation and ranked by distance, then by frequency rank in the
/// built-in wordlist (earlier = more common). Personal-dictionary
/// words rank first among equal distances.
///
/// Words with no Urdu letter (Latin, numbers) are never flagged.
class UrduSpellChecker {
  UrduSpellChecker({
    Iterable<String> extraWords = const [],
    Iterable<String> personalDictionary = const [],
    this.maxEditDistance = 2,
  }) {
    var rank = 0;
    for (final word in builtInWords) {
      _addToDictionary(word, rank++);
    }
    for (final word in extraWords) {
      _addToDictionary(word, rank++);
    }
    for (final word in personalDictionary) {
      addToPersonalDictionary(word);
    }
  }

  /// Maximum edit distance for suggestions (1 or 2 recommended).
  final int maxEditDistance;

  /// normalized form -> display form
  final Map<String, String> _dictionary = {};

  /// normalized form -> frequency rank (lower = more common)
  final Map<String, int> _rank = {};

  /// delete variant -> normalized dictionary words
  final Map<String, Set<String>> _deleteIndex = {};

  /// normalized form -> display form, user-added words.
  final Map<String, String> _personal = {};

  int get dictionarySize => _dictionary.length + _personal.length;

  /// Display forms of the personal dictionary.
  Set<String> get personalDictionary => _personal.values.toSet();

  void _addToDictionary(String word, int rank) {
    final normalized = normalizeUrdu(word.trim());
    if (normalized.isEmpty || _dictionary.containsKey(normalized)) return;
    _dictionary[normalized] = word.trim();
    _rank[normalized] = rank;
    for (final variant in _deletes(normalized, maxEditDistance)) {
      (_deleteIndex[variant] ??= <String>{}).add(normalized);
    }
  }

  /// Adds [word] to the personal dictionary (persist it in the app and
  /// pass it back via the constructor on next launch).
  void addToPersonalDictionary(String word) {
    final normalized = normalizeUrdu(word.trim());
    if (normalized.isEmpty) return;
    _personal[normalized] = word.trim();
    if (!_dictionary.containsKey(normalized)) {
      for (final variant in _deletes(normalized, maxEditDistance)) {
        (_deleteIndex[variant] ??= <String>{}).add(normalized);
      }
    }
  }

  bool removeFromPersonalDictionary(String word) =>
      _personal.remove(normalizeUrdu(word.trim())) != null;

  static const List<String> _suffixes = [
    'یوں',
    'یاں',
    'وں',
    'یں',
    'اں',
    'ے',
    'ی',
  ];

  bool _isKnownNormalized(String normalized) {
    if (_dictionary.containsKey(normalized) ||
        _personal.containsKey(normalized)) {
      return true;
    }
    // Light morphology: کتابوں / لڑکیاں / اچھے accepted when the stem
    // is a known word. Keeps the small built-in list usable.
    for (final suffix in _suffixes) {
      final normalizedSuffix = normalizeUrdu(suffix);
      if (normalized.length > normalizedSuffix.length + 1 &&
          normalized.endsWith(normalizedSuffix)) {
        final stem = normalized.substring(
          0,
          normalized.length - normalizedSuffix.length,
        );
        if (_dictionary.containsKey(stem) || _personal.containsKey(stem)) {
          return true;
        }
      }
    }
    return false;
  }

  /// True if [word] is spelled correctly (or is not an Urdu word).
  bool isCorrect(String word) {
    final normalized = normalizeUrdu(word.trim());
    if (normalized.isEmpty) return true;
    if (!normalized.runes.any(isUrduLetterRune)) return true;
    return _isKnownNormalized(normalized);
  }

  /// Suggestions for a misspelled [word], best first.
  /// Returns an empty list when the word is already correct.
  List<SpellSuggestion> suggest(String word, {int limit = 5}) {
    final normalized = normalizeUrdu(word.trim());
    if (normalized.isEmpty || _isKnownNormalized(normalized)) return const [];
    if (!normalized.runes.any(isUrduLetterRune)) return const [];
    final effectiveMax = normalized.runes.length <= 3
        ? math.min(1, maxEditDistance)
        : maxEditDistance;

    final candidates = <String>{};
    final variants = <String>{
      normalized,
      ..._deletes(normalized, effectiveMax),
      ..._transpositions(normalized),
    };
    for (final variant in variants) {
      if (_dictionary.containsKey(variant) || _personal.containsKey(variant)) {
        candidates.add(variant);
      }
      final indexed = _deleteIndex[variant];
      if (indexed != null) candidates.addAll(indexed);
    }

    final scored = <({String normalized, int distance})>[];
    for (final candidate in candidates) {
      final distance = editDistance(normalized, candidate);
      if (distance <= effectiveMax) {
        scored.add((normalized: candidate, distance: distance));
      }
    }
    scored.sort((a, b) {
      final byDistance = a.distance.compareTo(b.distance);
      if (byDistance != 0) return byDistance;
      final aPersonal = _personal.containsKey(a.normalized) ? 0 : 1;
      final bPersonal = _personal.containsKey(b.normalized) ? 0 : 1;
      if (aPersonal != bPersonal) return aPersonal.compareTo(bPersonal);
      final byRank = (_rank[a.normalized] ?? 1 << 30).compareTo(
        _rank[b.normalized] ?? 1 << 30,
      );
      if (byRank != 0) return byRank;
      return a.normalized.compareTo(b.normalized);
    });
    return scored
        .take(limit)
        .map(
          (s) => SpellSuggestion(
            _personal[s.normalized] ??
                _dictionary[s.normalized] ??
                s.normalized,
            s.distance,
          ),
        )
        .toList();
  }

  /// Checks every Urdu word in [text]; returns one [SpellIssue] per
  /// misspelled occurrence, with positions in the original text.
  List<SpellIssue> checkText(String text, {int suggestionLimit = 3}) {
    final issues = <SpellIssue>[];
    final suggestionCache = <String, List<SpellSuggestion>>{};
    for (final token in tokenizeWords(text)) {
      if (!token.word.runes.any(isUrduLetterRune)) continue;
      if (token.word.runes.length < 2) continue;
      if (isCorrect(token.word)) continue;
      final suggestions = suggestionCache.putIfAbsent(
        normalizeUrdu(token.word),
        () => suggest(token.word, limit: suggestionLimit),
      );
      issues.add(SpellIssue(token.word, token.start, token.end, suggestions));
    }
    return issues;
  }

  /// All strings obtained by deleting 1..[depth] runes from [word].
  static Set<String> _deletes(String word, int depth) {
    var frontier = <String>{word};
    final result = <String>{};
    for (var d = 0; d < depth; d++) {
      final next = <String>{};
      for (final current in frontier) {
        final runes = current.runes.toList();
        for (var i = 0; i < runes.length; i++) {
          final variant = String.fromCharCodes([
            ...runes.sublist(0, i),
            ...runes.sublist(i + 1),
          ]);
          if (variant.isNotEmpty && result.add(variant)) next.add(variant);
        }
      }
      frontier = next;
    }
    return result;
  }

  static Set<String> _transpositions(String word) {
    final runes = word.runes.toList();
    final result = <String>{};
    for (var i = 0; i + 1 < runes.length; i++) {
      final swapped = [...runes];
      final tmp = swapped[i];
      swapped[i] = swapped[i + 1];
      swapped[i + 1] = tmp;
      result.add(String.fromCharCodes(swapped));
    }
    return result;
  }

  /// Built-in common Urdu wordlist (900+ words, roughly frequency
  /// ordered: function words and everyday vocabulary first, then
  /// newspaper/government vocabulary). Exposed for inspection/tests.
  static const List<String> builtInWords = [
    // Function words, pronouns, postpositions
    'میں', 'نے', 'کو', 'کا', 'کی', 'کے', 'سے', 'پر', 'تک', 'لیے',
    'ساتھ',
    'بعد',
    'پہلے',
    'دوران',
    'خلاف',
    'مطابق',
    'بارے',
    'ذریعے',
    'بغیر',
    'علاوہ',
    'اندر', 'باہر', 'اوپر', 'نیچے', 'سامنے', 'پیچھے', 'قریب', 'دور', 'یہ', 'وہ',
    'اس', 'اسے', 'اسی', 'ان', 'انہیں', 'ہم', 'ہمیں', 'ہمارا', 'ہماری', 'ہمارے',
    'تم',
    'تمہیں',
    'تمہارا',
    'آپ',
    'میرا',
    'میری',
    'میرے',
    'مجھے',
    'مجھ',
    'تیرا',
    'تیری', 'تیرے', 'تجھے', 'کون', 'کیا', 'کب', 'کہاں', 'کیوں', 'کیسے', 'کتنا',
    'کتنی', 'کتنے', 'کوئی', 'کچھ', 'سب', 'ہر', 'خود', 'بھی', 'ہی', 'تو',
    'نہ', 'نہیں', 'ہاں', 'جی', 'اور', 'یا', 'لیکن', 'مگر', 'اگر', 'جب',
    'تب',
    'چونکہ',
    'لہذا',
    'یعنی',
    'بلکہ',
    'حالانکہ',
    'ورنہ',
    'تاکہ',
    'کہ',
    'جو',
    'جس', 'جن', 'جنہیں', 'جسے', 'جہاں', 'جدھر', 'ادھر', 'یہاں', 'وہاں', 'اب',
    'ابھی',
    'پھر',
    'کبھی',
    'ہمیشہ',
    'اکثر',
    'شاید',
    'ضرور',
    'بالکل',
    'تقریبا',
    'بہت',
    'زیادہ', 'کم', 'تھوڑا', 'کافی', 'صرف', 'بس', 'جلد', 'دیر', 'آج', 'کل',
    'پرسوں', 'روز', 'روزانہ', 'ہفتہ', 'مہینہ', 'سال', 'وقت', 'دن', 'رات', 'صبح',
    'شام',
    'دوپہر',
    'لمحہ',
    'گھنٹہ',
    'منٹ',
    'سیکنڈ',
    'تاریخ',
    'زمانہ',
    'عرصہ',
    'مدت',
    'آغاز', 'انجام', 'شروع', 'ختم', 'آخر', 'اول', 'دوم', 'سوم',
    // Common verb forms
    'ہے', 'ہیں', 'تھا', 'تھی', 'تھے', 'ہو', 'ہوں', 'ہوگا', 'ہوگی', 'ہونا',
    'کرنا', 'کیا', 'کرے', 'کریں', 'کرتا', 'کرتی', 'کرتے', 'کر', 'دیا', 'دی',
    'دیے', 'دینا', 'دے', 'لے', 'لیا', 'لی', 'لینا', 'گیا', 'گئی', 'گئے',
    'جانا', 'جائے', 'جائیں', 'آیا', 'آئی', 'آئے', 'آنا', 'رہا', 'رہی', 'رہے',
    'رہنا',
    'رکھا',
    'رکھنا',
    'رکھے',
    'کہا',
    'کہنا',
    'کہے',
    'سنا',
    'سننا',
    'دیکھا',
    'دیکھنا',
    'دیکھے',
    'ملا',
    'ملنا',
    'ملے',
    'ہوا',
    'ہوئی',
    'ہوئے',
    'بنایا',
    'بنانا',
    'بنا', 'بنی', 'چلا', 'چلنا', 'چلے', 'کھایا', 'پیا', 'پینا', 'سویا', 'سونا',
    'جاگا',
    'جاگنا',
    'بیٹھا',
    'بیٹھنا',
    'کھڑا',
    'کھڑے',
    'پڑھا',
    'پڑھنا',
    'پڑھے',
    'لکھا',
    'لکھنا',
    'لکھے',
    'سمجھا',
    'سمجھنا',
    'سمجھے',
    'جانتا',
    'جانتی',
    'جانتے',
    'چاہا',
    'چاہنا',
    'چاہیے',
    'چاہتے',
    'مانگا',
    'مانگنا',
    'پوچھا',
    'پوچھنا',
    'بتایا',
    'بتانا',
    'بتائے',
    'بولا',
    'بولنا',
    'بولے',
    'ہنسا',
    'ہنسنا',
    'رویا',
    'رونا',
    'ڈرا',
    'ڈرنا',
    'بھاگا',
    'بھاگنا',
    'رکا',
    'رکنا',
    'رکے',
    'کھیلا',
    'کھیلنا',
    'جیتا',
    'جیتنا',
    'ہارا',
    'ہارنا',
    'خریدا',
    'خریدنا',
    'بیچا',
    'بیچنا',
    'بھیجا',
    'بھیجنا',
    'بلایا',
    'بلانا',
    'لایا',
    'لانا',
    'پہنچا',
    'پہنچنا',
    'پہنچے',
    'نکلا',
    'نکلنا',
    'نکلے',
    'داخل',
    'شامل',
    'جاری',
    'بند',
    'کھلا',
    'کھلنا',
    'اٹھا',
    'اٹھنا',
    'اٹھے',
    'گرا',
    'گرنا',
    'گرے',
    'مرا',
    'مرنا',
    'جیا',
    'جینا',
    'بچا',
    'بچنا',
    'بچایا',
    'بچانا',
    'مارا',
    'مارنا',
    'لڑا',
    'لڑنا',
    'مانا',
    'ماننا', 'مانے', 'سوچا', 'سوچنا', 'سوچے',
    // Adjectives
    'اچھا', 'اچھی', 'اچھے', 'برا', 'بری', 'بڑا', 'بڑی', 'بڑے', 'چھوٹا', 'چھوٹی',
    'چھوٹے',
    'نیا',
    'نئی',
    'نئے',
    'پرانا',
    'پرانی',
    'پرانے',
    'لمبا',
    'لمبی',
    'اونچا',
    'اونچی',
    'نیچا',
    'موٹا',
    'موٹی',
    'پتلا',
    'پتلی',
    'بھاری',
    'ہلکا',
    'ہلکی',
    'سخت',
    'نرم',
    'گرم',
    'ٹھنڈا',
    'ٹھنڈی',
    'روشن',
    'اندھیرا',
    'صاف',
    'گندا',
    'گندی',
    'خالی',
    'بھرا',
    'بھری',
    'آسان',
    'مشکل',
    'ضروری',
    'اہم',
    'خاص',
    'عام',
    'مکمل',
    'ادھورا',
    'صحیح',
    'غلط',
    'سچا',
    'جھوٹا',
    'مضبوط',
    'کمزور',
    'تیز',
    'سست',
    'جلدی',
    'آہستہ',
    'خوش',
    'اداس',
    'غصہ',
    'پریشان',
    'مطمئن',
    'تیار',
    'حاضر',
    'غائب',
    'زندہ',
    'مردہ',
    'بیمار',
    'تندرست',
    'امیر',
    'غریب',
    'مہنگا',
    'مہنگی',
    'سستا',
    'سستی',
    'قیمتی',
    'مفت',
    'آزاد',
    'قید',
    'محفوظ',
    'خطرناک',
    'خوبصورت',
    'بدصورت',
    'دلچسپ',
    'مشہور',
    'معروف',
    'نامعلوم',
    'معلوم',
    'ممکن',
    'ناممکن',
    'لازمی',
    'اختیاری',
    'سرکاری',
    'نجی',
    'عوامی',
    'قومی',
    'ملکی',
    'مقامی',
    'شہری',
    'دیہی',
    'مذہبی',
    'سیاسی',
    'سماجی',
    'معاشی',
    'تعلیمی',
    'طبی',
    'قانونی',
    'فوجی',
    // Numbers and quantity
    'ایک', 'دو', 'تین', 'چار', 'پانچ', 'چھ', 'سات', 'آٹھ', 'نو', 'دس',
    'گیارہ',
    'بارہ',
    'تیرہ',
    'چودہ',
    'پندرہ',
    'سولہ',
    'سترہ',
    'اٹھارہ',
    'انیس',
    'بیس',
    'اکیس',
    'بائیس',
    'تئیس',
    'چوبیس',
    'پچیس',
    'چھبیس',
    'ستائیس',
    'اٹھائیس',
    'انتیس',
    'تیس',
    'چالیس', 'پچاس', 'ساٹھ', 'ستر', 'اسی', 'نوے', 'سو', 'ہزار', 'لاکھ', 'کروڑ',
    'ارب',
    'پہلا',
    'پہلی',
    'پہلے',
    'دوسرا',
    'دوسری',
    'دوسرے',
    'تیسرا',
    'تیسری',
    'چوتھا',
    'پانچواں',
    'چھٹا',
    'ساتواں',
    'آٹھواں',
    'نواں',
    'دسواں',
    'آدھا',
    'آدھی',
    'ڈیڑھ',
    'ڈھائی',
    'سوا', 'پونا', 'فیصد', 'حصہ', 'تعداد', 'مقدار', 'شرح', 'اوسط', 'مجموعی',
    // People, family, body
    'آدمی',
    'عورت',
    'مرد',
    'لڑکا',
    'لڑکی',
    'بچہ',
    'بچی',
    'بچے',
    'بوڑھا',
    'بوڑھی',
    'جوان',
    'دوست',
    'ساتھی',
    'خاندان',
    'ماں',
    'باپ',
    'والد',
    'والدہ',
    'والدین',
    'بھائی',
    'بہن',
    'بیٹا',
    'بیٹی',
    'بیوی',
    'شوہر',
    'دادا',
    'دادی',
    'نانا',
    'نانی',
    'چچا',
    'چچی',
    'ماموں',
    'ممانی',
    'خالہ',
    'خالو',
    'پھوپھی',
    'پھوپھا',
    'بھتیجا',
    'بھتیجی',
    'بھانجا',
    'بھانجی',
    'داماد',
    'بہو',
    'سسر',
    'ساس',
    'سر',
    'آنکھ',
    'آنکھیں',
    'کان',
    'ناک',
    'منہ',
    'دانت',
    'زبان',
    'گردن',
    'کندھا',
    'بازو',
    'ہاتھ',
    'انگلی',
    'انگلیاں',
    'سینہ',
    'پیٹ', 'کمر', 'ٹانگ', 'ٹانگیں', 'پاؤں', 'گھٹنا', 'دل', 'دماغ', 'خون', 'ہڈی',
    'جلد',
    'بال',
    'چہرہ',
    'پیشانی',
    'گال',
    'ہونٹ',
    'ٹھوڑی',
    'داڑھی',
    'مونچھ',
    'جسم',
    'جان', 'روح', 'سانس', 'آواز', 'نظر', 'سماعت',
    // Home, food, daily life
    'گھر',
    'کمرہ',
    'دروازہ',
    'کھڑکی',
    'دیوار',
    'چھت',
    'فرش',
    'سیڑھی',
    'صحن',
    'برآمدہ',
    'بستر',
    'کرسی',
    'میز',
    'الماری',
    'صندوق',
    'چابی',
    'تالا',
    'بتی',
    'پنکھا',
    'ہیٹر',
    'چولہا',
    'برتن',
    'گلاس',
    'پلیٹ',
    'چمچ',
    'چاقو',
    'کپڑے',
    'قمیض',
    'شلوار',
    'پاجامہ',
    'کوٹ',
    'جوتے',
    'چپل',
    'ٹوپی',
    'دوپٹہ',
    'چادر',
    'کمبل',
    'تکیہ',
    'صابن',
    'تولیہ',
    'کنگھی',
    'آئینہ',
    'کھانا',
    'روٹی',
    'چاول',
    'دال',
    'سبزی',
    'گوشت',
    'مرغی',
    'مچھلی',
    'انڈا', 'انڈے', 'دودھ', 'دہی', 'مکھن', 'گھی', 'تیل', 'نمک', 'مرچ', 'مصالحہ',
    'چینی', 'چائے', 'قہوہ', 'پانی', 'شربت', 'جوس', 'پھل', 'سیب', 'کیلا', 'آم',
    'انگور',
    'مالٹا',
    'لیموں',
    'تربوز',
    'خربوزہ',
    'آلو',
    'پیاز',
    'ٹماٹر',
    'لہسن',
    'ادرک',
    'گاجر',
    'مٹر',
    'بھنڈی',
    'کریلا',
    'بینگن',
    'پالک',
    'کھیرا',
    'مولی',
    'شلجم',
    'گوبھی',
    'آٹا', 'میدہ', 'بیسن', 'شہد', 'مٹھائی', 'بسکٹ', 'کیک',
    // Places, nature, things
    'شہر',
    'گاؤں',
    'قصبہ',
    'ضلع',
    'تحصیل',
    'صوبہ',
    'ملک',
    'سرحد',
    'علاقہ',
    'محلہ',
    'گلی',
    'سڑک',
    'چوک',
    'بازار',
    'دکان',
    'ہوٹل',
    'ریسٹورنٹ',
    'مسجد',
    'مندر',
    'گرجا',
    'مدرسہ',
    'اسکول',
    'کالج',
    'یونیورسٹی',
    'ہسپتال',
    'کلینک',
    'دفتر',
    'عدالت',
    'تھانہ',
    'جیل',
    'پارک',
    'باغ',
    'میدان',
    'پل',
    'دریا',
    'نہر',
    'جھیل',
    'سمندر',
    'پہاڑ',
    'وادی',
    'جنگل',
    'درخت',
    'پودا',
    'پھول',
    'گھاس',
    'زمین',
    'آسمان',
    'سورج',
    'چاند',
    'ستارہ',
    'ستارے',
    'بادل',
    'بارش',
    'ہوا',
    'آندھی',
    'طوفان',
    'بجلی',
    'برف',
    'دھوپ',
    'سایہ',
    'موسم',
    'گرمی',
    'سردی',
    'بہار',
    'خزاں',
    'سیلاب',
    'زلزلہ',
    'آگ',
    'دھواں',
    'مٹی',
    'پتھر',
    'ریت',
    'سونا',
    'چاندی',
    'لوہا',
    'تانبا',
    'لکڑی',
    'شیشہ',
    'پلاسٹک',
    'کاغذ',
    'کتاب',
    'قلم',
    'پنسل',
    'کاپی',
    'اخبار',
    'رسالہ',
    'خط',
    'تصویر',
    'نقشہ',
    'گاڑی',
    'بس', 'ٹرین', 'جہاز', 'کشتی', 'سائیکل', 'رکشہ', 'ٹرک', 'ایمبولینس',
    // Government, politics, law (newspaper core)
    'حکومت',
    'وزیر',
    'اعظم',
    'صدر',
    'وزیراعظم',
    'گورنر',
    'وزیراعلی',
    'اسمبلی',
    'سینیٹ',
    'پارلیمنٹ',
    'ارکان',
    'رکن',
    'چیئرمین',
    'اسپیکر',
    'اپوزیشن',
    'جماعت',
    'پارٹی',
    'انتخاب',
    'انتخابات',
    'ووٹ',
    'ووٹر',
    'امیدوار',
    'حلقہ',
    'نشست',
    'نشستیں',
    'اکثریت',
    'اقلیت',
    'قانون',
    'آئین',
    'عدلیہ',
    'جج',
    'وکیل',
    'پولیس',
    'فوج',
    'افسر',
    'اہلکار',
    'محکمہ',
    'وزارت',
    'سیکرٹری',
    'کمشنر',
    'انتظامیہ',
    'بلدیہ',
    'میئر',
    'کونسل',
    'مقدمہ',
    'مقدمات',
    'ملزم',
    'مجرم',
    'سزا',
    'جرمانہ',
    'گرفتار',
    'گرفتاری',
    'رہا',
    'ضمانت',
    'تفتیش',
    'رپورٹ',
    'بیان',
    'اعلان',
    'فیصلہ',
    'حکم',
    'نوٹس',
    'اجلاس',
    'ملاقات',
    'دورہ',
    'تقریب',
    'افتتاح',
    'منصوبہ',
    'منصوبے',
    'ترقی',
    'ترقیاتی',
    'بجٹ',
    'ٹیکس',
    'محصول',
    'قیمت',
    'قیمتیں',
    'مہنگائی',
    'روزگار',
    'ملازمت',
    'ملازم',
    'تنخواہ',
    'پنشن',
    'کاروبار',
    'تجارت',
    'صنعت',
    'زراعت',
    'کسان',
    'فصل',
    'فصلیں',
    'گندم',
    'کپاس',
    'کھاد',
    'بیج',
    'آبپاشی',
    'ڈیم',
    'گیس',
    'پیٹرول',
    'ڈیزل',
    'ایندھن',
    'توانائی',
    'سولر',
    // Education, health, society, economy
    'تعلیم',
    'طلبہ',
    'استاد',
    'اساتذہ',
    'پرنسپل',
    'امتحان',
    'امتحانات',
    'نتیجہ',
    'نتائج',
    'نمبر',
    'نمبرات',
    'ڈگری',
    'نصاب',
    'مضمون',
    'مضامین',
    'اردو',
    'انگریزی',
    'ریاضی',
    'سائنس',
    'جغرافیہ',
    'اسلامیات',
    'کمپیوٹر',
    'موبائل',
    'انٹرنیٹ',
    'ایپ',
    'سافٹ',
    'ویئر',
    'ٹیکنالوجی',
    'صحت',
    'بیماری',
    'مریض',
    'مریضوں',
    'ڈاکٹر',
    'نرس',
    'دوا',
    'دوائیں',
    'علاج',
    'آپریشن',
    'ویکسین',
    'بخار',
    'درد',
    'زخم',
    'حادثہ',
    'حادثات',
    'ہلاک',
    'زخمی',
    'لاش',
    'لاشیں',
    'تدفین',
    'جنازہ',
    'قبر',
    'قبرستان',
    'دعا',
    'عبادت',
    'روزہ',
    'رمضان',
    'عید',
    'حج',
    'عمرہ',
    'زکات',
    'صدقہ',
    'خیرات',
    'مدد',
    'امداد',
    'فلاح',
    'بہبود',
    'تنظیم',
    'ادارہ',
    'ادارے',
    'فاؤنڈیشن',
    'ٹرسٹ',
    'سوسائٹی',
    'کمیٹی',
    'بورڈ',
    'اتھارٹی',
    'ایجنسی',
    'کمپنی',
    'بینک',
    'اکاؤنٹ',
    'قرض',
    'قرضہ',
    'سود',
    'منافع',
    'نقصان',
    'سرمایہ',
    'مارکیٹ',
    'اسٹاک',
    'ڈالر',
    'روپیہ',
    'روپے',
    'پیسے',
    'کرنسی',
    'زرمبادلہ',
    'برآمدات',
    'درآمدات',
    'کسٹم',
    'بندرگاہ',
    'ایئرپورٹ',
    'ریلوے',
    'اسٹیشن',
    'اڈا', 'ٹکٹ', 'مسافر', 'مسافروں', 'سفر', 'پرواز', 'پروازیں',
    // Abstract / news vocabulary
    'بات',
    'باتیں',
    'کام',
    'مسئلہ',
    'مسائل',
    'حل',
    'وجہ',
    'وجوہات',
    'سبب',
    'اسباب',
    'اثر',
    'اثرات',
    'فائدہ',
    'خطرہ',
    'خطرات',
    'موقع',
    'مواقع',
    'کوشش',
    'کوششیں',
    'کامیابی',
    'ناکامی',
    'فتح',
    'شکست',
    'جنگ',
    'امن',
    'معاہدہ',
    'مذاکرات',
    'اختلاف',
    'اتفاق',
    'رائے',
    'خیال',
    'خیالات',
    'سوچ',
    'علم',
    'معلومات',
    'خبر',
    'خبریں',
    'اطلاع',
    'اطلاعات',
    'ذرائع',
    'ذریعہ',
    'حوالہ',
    'حوالے',
    'تفصیل',
    'تفصیلات',
    'صورتحال',
    'حالات',
    'واقعہ',
    'واقعات',
    'سانحہ',
    'سانحات',
    'دھماکہ',
    'دھماکے',
    'فائرنگ',
    'حملہ',
    'حملے',
    'کارروائی',
    'کارروائیاں',
    'چھاپہ',
    'چھاپے',
    'برآمد',
    'ضبط',
    'قبضہ',
    'قبضے',
    'رہائی',
    'رہائش',
    'تعمیر',
    'تعمیرات',
    'مرمت',
    'صفائی',
    'ستھرائی',
    'نکاسی',
    'فراہمی',
    'سپلائی',
    'قلت',
    'بحران',
    'شکایت',
    'شکایات',
    'مطالبہ',
    'مطالبات',
    'احتجاج',
    'مظاہرہ',
    'مظاہرے',
    'ہڑتال',
    'دھرنا',
    'ریلی',
    'جلسہ',
    'جلوس',
    'کانفرنس',
    'سیمینار',
    'ورکشاپ',
    'تربیت',
    'تربیتی',
    'مہم',
    'مہمات',
    'آگاہی',
    'شعور',
    'حقوق',
    'حق',
    'انصاف',
    'ظلم',
    'زیادتی',
    'تشدد',
    'جرائم',
    'جرم',
    'چوری',
    'ڈکیتی',
    'قتل',
    'اغوا',
    'لوگ',
    'لوگوں',
    'عوام',
    'شہریوں',
    'رہائشی',
    'مکین',
    'باشندے',
    'آبادی',
    'نسل',
    'نسلیں',
    'قوم',
    'قومیں',
    'ملت',
    'امت',
    'مذہب',
    'مذاہب',
    'فرقہ',
    'عقیدہ',
    'ایمان',
    'اللہ',
    'رسول',
    'نبی',
    'قرآن',
    'حدیث',
    'سنت',
    'شریعت',
    'فتوی',
    'مفتی',
    'مولانا',
    'حافظ',
    'قاری',
    'امام', 'خطیب', 'موذن',
    // Places
    'پاکستان',
    'کراچی',
    'لاہور',
    'اسلام',
    'آباد',
    'پشاور',
    'کوئٹہ',
    'ملتان',
    'فیصل',
    'راولپنڈی',
    'حیدرآباد',
    'گوجرانوالہ',
    'سیالکوٹ',
    'بہاولپور',
    'سرگودھا',
    'سکھر',
    'لاڑکانہ',
    'میرپور',
    'مظفرآباد',
    'گلگت',
    'بلتستان',
    'خیبر',
    'پختونخوا',
    'پنجاب',
    'سندھ',
    'بلوچستان',
    'کشمیر',
    'بھارت',
    'افغانستان',
    'ایران',
    'چین',
    'امریکہ',
    'برطانیہ',
    'سعودی',
    'عرب',
    'امارات',
    'قطر',
    'ترکی',
    'روس',
    'یورپ',
    'ایشیا', 'دنیا', 'عالم',
    // Sports
    'کھیل',
    'کھلاڑی',
    'ٹیم',
    'ٹیمیں',
    'میچ',
    'میچز',
    'کرکٹ',
    'ہاکی',
    'فٹبال',
    'ٹینس',
    'بیڈمنٹن',
    'اسکواش',
    'کپتان',
    'کوچ',
    'اسٹیڈیم',
    'گراؤنڈ',
    'وکٹ',
    'وکٹیں',
    'رنز',
    'سنچری',
    'گیند',
    'فیلڈنگ',
    'کیچ',
    'آؤٹ',
    'اننگز',
    'اوور',
    'ٹاس',
    'ٹورنامنٹ',
    'لیگ',
    'کپ',
    'ٹرافی', 'میڈل', 'تمغہ', 'چیمپئن', 'فائنل', 'گول',
  ];
}

/// Levenshtein edit distance with adjacent transposition counted as
/// one edit (optimal string alignment), over runes.
int editDistance(String a, String b) {
  final ar = a.runes.toList();
  final br = b.runes.toList();
  if (ar.isEmpty) return br.length;
  if (br.isEmpty) return ar.length;
  final dp = List.generate(
    ar.length + 1,
    (i) =>
        List<int>.generate(br.length + 1, (j) => i == 0 ? j : (j == 0 ? i : 0)),
  );
  for (var i = 1; i <= ar.length; i++) {
    for (var j = 1; j <= br.length; j++) {
      final cost = ar[i - 1] == br[j - 1] ? 0 : 1;
      var best = math.min(
        math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1),
        dp[i - 1][j - 1] + cost,
      );
      if (i > 1 && j > 1 && ar[i - 1] == br[j - 2] && ar[i - 2] == br[j - 1]) {
        best = math.min(best, dp[i - 2][j - 2] + 1);
      }
      dp[i][j] = best;
    }
  }
  return dp[ar.length][br.length];
}

// ---------------------------------------------------------------------------
// Keywords, extractive summary (TextRank over TF-IDF cosine graph)
// ---------------------------------------------------------------------------

/// Urdu stopwords excluded from keyword/summary scoring (normalized
/// forms are computed at runtime).
const Set<String> urduStopwords = {
  'میں',
  'نے',
  'کو',
  'کا',
  'کی',
  'کے',
  'سے',
  'پر',
  'تک',
  'لیے',
  'ساتھ',
  'بعد',
  'پہلے',
  'یہ',
  'وہ',
  'اس',
  'ان',
  'ہم',
  'تم',
  'آپ',
  'میرا',
  'میری',
  'میرے',
  'ہے',
  'ہیں',
  'تھا',
  'تھی',
  'تھے',
  'ہو',
  'ہوں',
  'ہوگا',
  'ہوگی',
  'کر',
  'کیا',
  'اور',
  'یا',
  'لیکن',
  'مگر',
  'اگر',
  'جب',
  'تب',
  'کہ',
  'جو',
  'بھی',
  'ہی',
  'تو',
  'نہ',
  'نہیں',
  'ایک',
  'دو',
  'گئی',
  'گیا',
  'گئے',
  'رہا',
  'رہی',
  'رہے',
  'ہوا',
  'ہوئی',
  'ہوئے',
  'کرتا',
  'کرتی',
  'کرتے',
  'کرنا',
  'ہونا',
  'دیا',
  'دی',
  'لیا',
  'لی',
  'اب',
  'پھر',
  'کبھی',
  'بہت',
  'زیادہ',
  'کم',
  'صرف',
  'اسے',
  'انہیں',
  'ہمیں',
  'مجھے',
  'کون',
  'کب',
  'کہاں',
  'کیوں',
  'کیسے',
  'کوئی',
  'کچھ',
  'سب',
  'ہر',
  'خود',
  'جی',
  'ہاں',
  'چاہیے',
  'گا',
  'گی',
  'گے',
  'والا',
  'والی',
  'والے',
  'طرح',
  'ذریعے',
  'بارے',
  'دوران',
  'خلاف',
  'مطابق',
  'علاوہ',
  'بغیر',
};

final Set<String> _normalizedStopwords = urduStopwords
    .map(normalizeUrdu)
    .toSet();

/// Content words of [text]: normalized, stopwords and pure numbers
/// removed, order preserved.
List<String> contentWords(String text) {
  final result = <String>[];
  for (final token in tokenizeWords(text)) {
    final normalized = normalizeUrdu(token.word);
    if (normalized.length < 2) continue;
    if (_normalizedStopwords.contains(normalized)) continue;
    if (!normalized.runes.any(isUrduLetterRune) &&
        !normalized.runes.any((r) => r >= 0x61 && r <= 0x7A)) {
      continue; // pure number / symbol
    }
    result.add(normalized);
  }
  return result;
}

/// A keyword with its TF-IDF-ish score.
class KeywordScore {
  const KeywordScore(this.word, this.score, this.count);

  final String word;
  final double score;
  final int count;

  @override
  String toString() =>
      'KeywordScore($word, ${score.toStringAsFixed(2)}, $count)';
}

Map<String, double> _idfByWord(List<List<String>> documents) {
  final df = <String, int>{};
  for (final doc in documents) {
    for (final word in doc.toSet()) {
      df[word] = (df[word] ?? 0) + 1;
    }
  }
  final n = documents.length;
  return {
    for (final entry in df.entries)
      entry.key: math.log((n + 1) / (entry.value + 1)) + 1,
  };
}

/// Top keywords of [text] by term frequency weighted with inverse
/// sentence frequency. Words are returned in normalized form.
List<KeywordScore> extractKeywords(String text, {int limit = 10}) {
  final sentences = splitSentences(text);
  final docs = sentences.map(contentWords).toList();
  if (docs.isEmpty) docs.add(contentWords(text));
  final idf = _idfByWord(docs);
  final counts = <String, int>{};
  for (final doc in docs) {
    for (final word in doc) {
      counts[word] = (counts[word] ?? 0) + 1;
    }
  }
  final keywords =
      counts.entries
          .map((e) => KeywordScore(e.key, e.value * (idf[e.key] ?? 1), e.value))
          .toList()
        ..sort((a, b) {
          final byScore = b.score.compareTo(a.score);
          return byScore != 0 ? byScore : b.count.compareTo(a.count);
        });
  return keywords.take(limit).toList();
}

/// Result of [summarize].
class SummaryResult {
  const SummaryResult(this.sentences, this.sentenceIndices);

  /// Selected sentences, in original article order.
  final List<String> sentences;

  /// Index of each selected sentence in the original article.
  final List<int> sentenceIndices;

  String get text => sentences.join(' ');
}

/// Extractive summary: builds a sentence graph with TF-IDF cosine
/// similarity edges, ranks sentences with TextRank (PageRank,
/// damping 0.85), and returns the top [maxSentences] sentences in
/// original order. Every returned sentence is copied verbatim from
/// the article — nothing is invented.
SummaryResult summarize(String text, {int maxSentences = 3}) {
  final sentences = splitSentences(text);
  if (sentences.isEmpty || maxSentences <= 0) {
    return const SummaryResult([], []);
  }
  if (sentences.length <= maxSentences) {
    return SummaryResult(sentences, [
      for (var i = 0; i < sentences.length; i++) i,
    ]);
  }
  final docs = sentences.map(contentWords).toList();
  final idf = _idfByWord(docs);
  final vectors = <Map<String, double>>[
    for (final doc in docs)
      () {
        final vector = <String, double>{};
        for (final word in doc) {
          vector[word] = (vector[word] ?? 0) + (idf[word] ?? 1);
        }
        return vector;
      }(),
  ];
  double cosine(int a, int b) {
    final va = vectors[a];
    final vb = vectors[b];
    if (va.isEmpty || vb.isEmpty) return 0;
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (final entry in va.entries) {
      normA += entry.value * entry.value;
      final other = vb[entry.key];
      if (other != null) dot += entry.value * other;
    }
    for (final value in vb.values) {
      normB += value * value;
    }
    if (normA == 0 || normB == 0) return 0;
    return dot / (math.sqrt(normA) * math.sqrt(normB));
  }

  final n = sentences.length;
  final similarity = List.generate(
    n,
    (i) => List<double>.generate(n, (j) => i == j ? 0 : cosine(i, j)),
  );
  final outWeight = [
    for (var i = 0; i < n; i++)
      similarity[i].fold<double>(0, (sum, w) => sum + w),
  ];
  const damping = 0.85;
  var ranks = List<double>.filled(n, 1 / n);
  for (var iteration = 0; iteration < 100; iteration++) {
    final next = List<double>.filled(n, (1 - damping) / n);
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        if (i == j || similarity[j][i] == 0 || outWeight[j] == 0) continue;
        next[i] += damping * ranks[j] * similarity[j][i] / outWeight[j];
      }
    }
    var delta = 0.0;
    for (var i = 0; i < n; i++) {
      delta += (next[i] - ranks[i]).abs();
    }
    ranks = next;
    if (delta < 1e-6) break;
  }
  // Small lead bias: newspaper leads carry the story.
  final scores = [for (var i = 0; i < n; i++) ranks[i] * (1 + 0.15 / (i + 1))];
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) => scores[b].compareTo(scores[a]));
  final chosen = order.take(maxSentences).toList()..sort();
  return SummaryResult([for (final i in chosen) sentences[i]], chosen);
}

// ---------------------------------------------------------------------------
// Headline / sub-headline suggestions (extractive)
// ---------------------------------------------------------------------------

/// Extractive headline and sub-headline candidates.
class HeadlineSuggestions {
  const HeadlineSuggestions(this.headlines, this.subheadlines);

  final List<String> headlines;
  final List<String> subheadlines;
}

const Set<String> _trailingTrimWords = {
  'میں',
  'سے',
  'کو',
  'کا',
  'کی',
  'کے',
  'پر',
  'اور',
  'ہے',
  'ہیں',
  'تھا',
  'تھی',
  'تھے',
  'نے',
  'تک',
  'لیے',
  'بھی',
  'گا',
  'گی',
  'گے',
  'رہا',
  'رہی',
  'رہے',
  'ہوا',
  'ہوئی',
  'ہوئے',
  'کر',
  'کہ',
  'جو',
  'تو',
  'ہی',
};

String _trimClause(String clause) {
  var words = clause.trim().split(RegExp(r'\s+'));
  while (words.length > 2 &&
      _trailingTrimWords.contains(normalizeUrdu(words.last))) {
    words = words.sublist(0, words.length - 1);
  }
  var result = words.join(' ');
  result = result.replaceAll(RegExp(r'[۔؟!?.،؛:]+$'), '').trim();
  return result;
}

List<String> _clausesOf(String text) {
  final clauses = <String>[];
  for (final sentence in splitSentences(text)) {
    for (final part in sentence.split(RegExp(r'[،؛:—–\-]+'))) {
      final trimmed = _trimClause(part);
      if (tokenizeWords(trimmed).length >= 3) clauses.add(trimmed);
    }
  }
  return clauses;
}

/// Suggests headlines and sub-headlines for an article.
///
/// Fully extractive: every suggestion is a clause copied from the
/// article text (trailing postpositions/auxiliaries trimmed), scored
/// by TF-IDF keyword weight, early position, presence of figures,
/// and closeness to an ideal headline length. No facts are invented.
HeadlineSuggestions suggestHeadlines(
  String text, {
  int headlineCount = 3,
  int subheadlineCount = 3,
  int maxHeadlineWords = 12,
}) {
  final clauses = _clausesOf(text);
  if (clauses.isEmpty) return const HeadlineSuggestions([], []);
  final keywordWeight = {
    for (final k in extractKeywords(text, limit: 40)) k.word: k.score,
  };

  double score(String clause, int position, {required bool headline}) {
    final words = contentWords(clause);
    if (words.isEmpty) return -1;
    var weight = 0.0;
    for (final word in words.toSet()) {
      weight += keywordWeight[word] ?? 0.5;
    }
    var result = weight / math.sqrt(words.length);
    result *= 1 + 0.6 / (position + 1); // lead bias
    final wordCount = tokenizeWords(clause).length;
    final ideal = headline ? 7 : 14;
    result *= 1 / (1 + (wordCount - ideal).abs() / ideal);
    if (clause.runes.any(_isDigitRune)) result *= 1.25; // figures sell
    return result;
  }

  List<String> pick({
    required int count,
    required bool headline,
    required Set<String> excludeNormalized,
  }) {
    final scored = <({String clause, double score})>[];
    final seen = <String>{...excludeNormalized};
    for (var i = 0; i < clauses.length; i++) {
      final clause = clauses[i];
      final wordCount = tokenizeWords(clause).length;
      if (headline && wordCount > maxHeadlineWords) continue;
      if (!headline && wordCount < 6) continue;
      final normalized = normalizeUrdu(clause);
      if (!seen.add(normalized)) continue;
      scored.add((clause: clause, score: score(clause, i, headline: headline)));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(count).map((s) => s.clause).toList();
  }

  final headlines = pick(
    count: headlineCount,
    headline: true,
    excludeNormalized: const {},
  );
  final subheadlines = pick(
    count: subheadlineCount,
    headline: false,
    excludeNormalized: headlines.map(normalizeUrdu).toSet(),
  );
  return HeadlineSuggestions(headlines, subheadlines);
}

// ---------------------------------------------------------------------------
// Auto-layout helpers
// ---------------------------------------------------------------------------

/// Measures rendered width of [text] at [fontSize] (e.g. via
/// TextPainter in the UI layer). Must be monotonic in font size.
typedef TextMeasureCallback = double Function(String text, double fontSize);

/// Largest font size (multiple of [step], within
/// [minFontSize]..[maxFontSize]) at which [text] fits [maxWidth]
/// according to [measure]. Binary search. Returns [minFontSize] when
/// even that does not fit, [maxFontSize] when everything fits.
double autoFitFontSize({
  required String text,
  required double maxWidth,
  required TextMeasureCallback measure,
  double minFontSize = 10,
  double maxFontSize = 72,
  double step = 0.5,
}) {
  assert(minFontSize > 0 && maxFontSize >= minFontSize && step > 0);
  if (measure(text, maxFontSize) <= maxWidth) return maxFontSize;
  if (measure(text, minFontSize) > maxWidth) return minFontSize;
  var lo = minFontSize; // known to fit
  var hi = maxFontSize; // known not to fit
  while (hi - lo > step) {
    final mid = (lo + hi) / 2;
    if (measure(text, mid) <= maxWidth) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  // Snap to a step multiple so the result is a clean size, then step
  // up while it still fits (binary search approaches from below).
  var snapped = (lo / step).floor() * step;
  if (snapped < minFontSize) snapped = minFontSize;
  while (snapped + step <= maxFontSize &&
      measure(text, snapped + step) <= maxWidth) {
    snapped += step;
  }
  return snapped;
}

/// Result of [balanceColumns].
class ColumnBalanceResult {
  const ColumnBalanceResult(this.columns, this.columnHeights);

  /// Paragraph indices per column, in reading order.
  final List<List<int>> columns;

  /// Total height of each column (including inter-paragraph gaps).
  final List<double> columnHeights;

  double get maxHeight =>
      columnHeights.isEmpty ? 0 : columnHeights.reduce(math.max);

  double get minHeight =>
      columnHeights.isEmpty ? 0 : columnHeights.reduce(math.min);

  /// max - min column height; 0 is perfectly balanced.
  double get imbalance => maxHeight - minHeight;
}

/// Splits paragraphs (given by [paragraphHeights]) into [columnCount]
/// contiguous columns minimizing the tallest column height — the
/// classic partition DP. Ties break toward smaller total imbalance.
/// Extra columns (more columns than paragraphs) come back empty.
ColumnBalanceResult balanceColumns({
  required List<double> paragraphHeights,
  required int columnCount,
  double paragraphGap = 0,
}) {
  final columns = math.max(1, columnCount);
  final n = paragraphHeights.length;
  if (n == 0) {
    return ColumnBalanceResult(
      List.generate(columns, (_) => <int>[]),
      List.filled(columns, 0),
    );
  }
  // prefix[i] = height of paragraphs [0, i) including gaps between them.
  final prefix = List<double>.filled(n + 1, 0);
  for (var i = 0; i < n; i++) {
    prefix[i + 1] =
        prefix[i] + paragraphHeights[i] + (i > 0 ? paragraphGap : 0);
  }
  double rangeHeight(int from, int to) {
    // paragraphs [from, to)
    if (to <= from) return 0;
    var height = prefix[to] - prefix[from];
    if (from > 0) height -= paragraphGap;
    return height;
  }

  final effectiveColumns = math.min(columns, n);
  // dp[k][i] = best (min possible max column height) for first i
  // paragraphs in k columns; cut[k][i] = start index of last column.
  const infinity = double.infinity;
  final dp = List.generate(
    effectiveColumns + 1,
    (_) => List<double>.filled(n + 1, infinity),
  );
  final cut = List.generate(
    effectiveColumns + 1,
    (_) => List<int>.filled(n + 1, 0),
  );
  dp[0][0] = 0;
  for (var k = 1; k <= effectiveColumns; k++) {
    for (var i = k; i <= n; i++) {
      for (var j = k - 1; j < i; j++) {
        if (dp[k - 1][j] == infinity) continue;
        final candidate = math.max(dp[k - 1][j], rangeHeight(j, i));
        if (candidate < dp[k][i]) {
          dp[k][i] = candidate;
          cut[k][i] = j;
        }
      }
    }
  }
  final resultColumns = <List<int>>[];
  var end = n;
  for (var k = effectiveColumns; k >= 1; k--) {
    final start = cut[k][end];
    resultColumns.add([for (var i = start; i < end; i++) i]);
    end = start;
  }
  final ordered = resultColumns.reversed.toList();
  while (ordered.length < columns) {
    ordered.add(<int>[]);
  }
  final heights = [
    for (final column in ordered)
      column.isEmpty ? 0.0 : rangeHeight(column.first, column.last + 1),
  ];
  return ColumnBalanceResult(ordered, heights);
}

/// Estimates rendered height of [text] with a greedy word wrap:
/// [charsPerLine] average characters per line, [lineHeight] per line.
double estimateTextHeight(
  String text, {
  required int charsPerLine,
  required double lineHeight,
}) {
  if (text.trim().isEmpty) return 0;
  final limit = math.max(1, charsPerLine);
  var lines = 1;
  var current = 0;
  for (final token in tokenizeWords(text)) {
    final wordLength = token.word.runes.length;
    if (current == 0) {
      current = wordLength;
    } else if (current + 1 + wordLength <= limit) {
      current += 1 + wordLength;
    } else {
      lines++;
      current = wordLength;
    }
    while (current > limit) {
      lines++;
      current -= limit;
    }
  }
  return lines * lineHeight;
}

/// Convenience: estimate paragraph heights from text and balance them
/// into [columnCount] columns.
ColumnBalanceResult balanceParagraphs({
  required List<String> paragraphs,
  required int columnCount,
  required int charsPerLine,
  required double lineHeight,
  double paragraphGap = 0,
}) => balanceColumns(
  paragraphHeights: [
    for (final p in paragraphs)
      estimateTextHeight(p, charsPerLine: charsPerLine, lineHeight: lineHeight),
  ],
  columnCount: columnCount,
  paragraphGap: paragraphGap,
);

/// What to do when content does not fit its box, in ladder order.
enum OverflowAction {
  /// Content fits as-is.
  fits,

  /// Reduce font size (still at or above the minimum readable size).
  shrinkFont,

  /// Font already at minimum; tighten line height.
  tightenLeading,

  /// Reduce paragraph spacing.
  reduceSpacing,

  /// Add another column (widen the box / reflow).
  addColumn,

  /// Truncate with an ellipsis.
  truncate,

  /// Flow the remainder to the next box/page.
  flowToNext,
}

/// Decision returned by [decideOverflow].
class OverflowDecision {
  const OverflowDecision({
    required this.action,
    required this.suggestedFontSize,
    required this.suggestedLineHeightFactor,
    required this.overflowRatio,
  });

  final OverflowAction action;

  /// Font size to use after applying the decision.
  final double suggestedFontSize;

  /// Line-height factor to use after applying the decision.
  final double suggestedLineHeightFactor;

  /// contentHeight / availableHeight (> 1 means overflow).
  final double overflowRatio;

  @override
  String toString() =>
      'OverflowDecision($action, font: $suggestedFontSize, '
      'leading: $suggestedLineHeightFactor, ratio: $overflowRatio)';
}

/// Overflow ladder: given how tall the content is vs the box, decide
/// the least-destructive fix, in order: shrink font → tighten leading
/// → reduce paragraph spacing → add a column → truncate → flow to
/// next box/page.
///
/// Height model: shrinking the font by factor s shrinks height by
/// roughly s² (smaller glyphs and more characters per line), so the
/// needed scale is sqrt(available / content). Leading and spacing
/// scale height linearly for their share.
OverflowDecision decideOverflow({
  required double contentHeight,
  required double availableHeight,
  required double currentFontSize,
  double minFontSize = 9,
  double currentLineHeightFactor = 1.6,
  double minLineHeightFactor = 1.25,
  double paragraphSpacingHeight = 0,
  bool canAddColumn = false,
  int currentColumns = 1,
  bool canTruncate = false,
}) {
  final ratio = availableHeight <= 0
      ? double.infinity
      : contentHeight / availableHeight;
  OverflowDecision decision(
    OverflowAction action, {
    double? fontSize,
    double? leading,
  }) => OverflowDecision(
    action: action,
    suggestedFontSize: fontSize ?? currentFontSize,
    suggestedLineHeightFactor: leading ?? currentLineHeightFactor,
    overflowRatio: ratio,
  );

  if (ratio <= 1) return decision(OverflowAction.fits);

  // 1. Shrink font (height ~ scale^2).
  final neededScale = math.sqrt(1 / ratio);
  final shrunkFont = currentFontSize * neededScale;
  if (shrunkFont >= minFontSize) {
    return decision(OverflowAction.shrinkFont, fontSize: shrunkFont);
  }

  // 2. Font at minimum + tightest leading: combined height factor.
  final fontFactor = math.pow(minFontSize / currentFontSize, 2).toDouble();
  final leadingFactor = minLineHeightFactor / currentLineHeightFactor;
  if (ratio * fontFactor * leadingFactor <= 1) {
    return decision(
      OverflowAction.tightenLeading,
      fontSize: minFontSize,
      leading: minLineHeightFactor,
    );
  }

  // 3. Also removing paragraph spacing closes the gap?
  final heightAfterShrink = contentHeight * fontFactor * leadingFactor;
  if (paragraphSpacingHeight > 0 &&
      heightAfterShrink - paragraphSpacingHeight <= availableHeight) {
    return decision(
      OverflowAction.reduceSpacing,
      fontSize: minFontSize,
      leading: minLineHeightFactor,
    );
  }

  // 4. One more column multiplies capacity by (c+1)/c.
  if (canAddColumn && currentColumns >= 1) {
    final capacityGain = (currentColumns + 1) / currentColumns;
    if (ratio / capacityGain <= 1 / (fontFactor * leadingFactor)) {
      return decision(
        OverflowAction.addColumn,
        fontSize: minFontSize,
        leading: minLineHeightFactor,
      );
    }
  }

  // 5/6. Last resorts.
  if (canTruncate) {
    return decision(
      OverflowAction.truncate,
      fontSize: minFontSize,
      leading: minLineHeightFactor,
    );
  }
  return decision(
    OverflowAction.flowToNext,
    fontSize: minFontSize,
    leading: minLineHeightFactor,
  );
}

// ---------------------------------------------------------------------------
// Facade
// ---------------------------------------------------------------------------

/// Convenience facade bundling the tools with a spell checker that
/// carries the user's personal dictionary.
class TextIntelligenceService {
  TextIntelligenceService({Iterable<String> personalDictionary = const []})
    : spellChecker = UrduSpellChecker(personalDictionary: personalDictionary);

  final UrduSpellChecker spellChecker;

  List<TextMatch> find(String text, String query, {bool wholeWord = false}) =>
      findAll(text, query, wholeWord: wholeWord);

  ReplaceResult replace(
    String text,
    String query,
    String replacement, {
    bool wholeWord = false,
  }) => findAndReplace(text, query, replacement, wholeWord: wholeWord);

  TextCounts counts(String text) => countText(text);

  List<SpellIssue> spellCheck(String text) => spellChecker.checkText(text);

  SummaryResult summary(String text, {int maxSentences = 3}) =>
      summarize(text, maxSentences: maxSentences);

  HeadlineSuggestions headlines(String text) => suggestHeadlines(text);
}
