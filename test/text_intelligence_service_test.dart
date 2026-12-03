import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/services/text_intelligence_service.dart';

// Arabic-script variants built from escapes so the test intent is clear:
// ك = U+0643, ي = U+064A, ه = U+0647.
const arabicKitab = '\u0643\u062A\u0627\u0628'; // كتاب
const arabicYeh = '\u064A\u0647'; // يه

const article =
    'حکومت نے مہنگائی کم کرنے کے لیے نیا منصوبہ شروع کیا ہے۔ '
    'مہنگائی کی وجہ سے عوام پریشان ہیں اور قیمتیں روز بڑھ رہی ہیں۔ '
    'حکومت کا منصوبہ مہنگائی کم کرے گا اور عوام کو ریلیف ملے گا۔ '
    'وزیراعظم نے کہا کہ مہنگائی کم کرنا حکومت کی اولین ترجیح ہے۔ '
    'موسم خوشگوار رہا اور بارش کا امکان ہے۔ '
    'عوام نے حکومت کے منصوبے کا خیرمقدم کیا اور مہنگائی میں کمی کی امید ظاہر کی۔';

void main() {
  group('normalization', () {
    test('Arabic kaf/yeh/heh fold to Urdu forms', () {
      expect(normalizeUrdu(arabicKitab), 'کتاب');
      expect(normalizeUrdu(arabicYeh), 'یہ');
    });

    test('diacritics and tatweel are stripped', () {
      expect(normalizeUrdu('ک\u0650تاب'), 'کتاب'); // kasra
      expect(normalizeUrdu('کت\u0640اب'), 'کتاب'); // tatweel
    });

    test('Urdu and Arabic-Indic digits fold to ASCII', () {
      expect(normalizeUrdu('۱۲۳'), '123');
      expect(normalizeUrdu('١٢٣'), '123');
    });
  });

  group('find & replace', () {
    test('finds Arabic-script variant, positions index original text', () {
      final text = '$arabicKitab اور کتاب دونوں';
      final matches = findAll(text, 'کتاب');
      expect(matches, hasLength(2));
      expect(matches.first.matchedText, arabicKitab);
      for (final match in matches) {
        expect(text.substring(match.start, match.end), match.matchedText);
      }
    });

    test('query in Arabic script finds Urdu text', () {
      expect(findAll('یہ کتاب ہے', arabicYeh), hasLength(1));
    });

    test('diacritics in text do not block a match', () {
      const text = 'ک\u0650تاب پڑھو';
      final matches = findAll(text, 'کتاب');
      expect(matches, hasLength(1));
      expect(matches.single.start, 0);
      expect(
        text.substring(matches.single.start, matches.single.end),
        'ک\u0650تاب',
      );
    });

    test('digit folding: ASCII query finds Urdu digits', () {
      final matches = findAll('قیمت ۱۲۳ روپے ہے', '123');
      expect(matches, hasLength(1));
      expect(matches.single.matchedText, '۱۲۳');
    });

    test('whole word excludes longer words containing the query', () {
      const text = 'کتابیں اور کتاب';
      expect(findAll(text, 'کتاب'), hasLength(2));
      final whole = findAll(text, 'کتاب', wholeWord: true);
      expect(whole, hasLength(1));
      expect(whole.single.start, text.indexOf(' کتاب') + 1);
    });

    test('replace swaps every normalized match', () {
      final result = findAndReplace('$arabicKitab اور کتاب', 'کتاب', 'رسالہ');
      expect(result.count, 2);
      expect(result.text, 'رسالہ اور رسالہ');
    });

    test('empty query finds nothing', () {
      expect(findAll('کتاب', ''), isEmpty);
      expect(findAndReplace('کتاب', '', 'x').count, 0);
    });
  });

  group('counting', () {
    test('Urdu words, sentences and urduWords', () {
      final counts = countText('حکومت نے اعلان کیا۔ عوام خوش ہیں؟');
      expect(counts.words, 7);
      expect(counts.sentences, 2);
      expect(counts.urduWords, 7);
      expect(counts.paragraphs, 1);
    });

    test('characters with and without spaces', () {
      final counts = countText('اب cd');
      expect(counts.characters, 5);
      expect(counts.charactersNoSpaces, 4);
      expect(counts.words, 2);
      expect(counts.urduWords, 1);
    });

    test('paragraphs and lines', () {
      final counts = countText('ایک\n\nدو\nتین');
      expect(counts.paragraphs, 2);
      expect(counts.lines, 4); // blank line counts
    });

    test('decimal point is not a sentence end', () {
      expect(splitSentences('قیمت 1.5 روپے ہے۔'), hasLength(1));
    });

    test('ZWNJ-joined form counts as one word', () {
      expect(countText('کتاب\u200Cخانہ').words, 1);
    });

    test('empty text counts zero', () {
      final counts = countText('');
      expect(counts.words, 0);
      expect(counts.sentences, 0);
      expect(counts.readingTimeMinutes, 0);
    });
  });

  group('spell checker', () {
    test('built-in wordlist has at least 800 words', () {
      expect(UrduSpellChecker.builtInWords.length, greaterThanOrEqualTo(800));
      expect(UrduSpellChecker().dictionarySize, greaterThanOrEqualTo(800));
    });

    test('common words and suffixed forms are correct', () {
      final checker = UrduSpellChecker();
      expect(checker.isCorrect('کتاب'), isTrue);
      expect(checker.isCorrect('حکومت'), isTrue);
      expect(checker.isCorrect('پاکستان'), isTrue);
      expect(checker.isCorrect('کتابوں'), isTrue); // stem + وں
      expect(checker.isCorrect('لڑکیاں'), isTrue); // stem + یاں
      expect(checker.isCorrect(arabicKitab), isTrue); // Arabic variant
    });

    test('Latin words and numbers are never flagged', () {
      final checker = UrduSpellChecker();
      expect(checker.checkText('Hello 123 کتاب'), isEmpty);
    });

    test('suggests correction for substitution typo', () {
      final checker = UrduSpellChecker();
      final suggestions = checker.suggest('حکومط');
      expect(suggestions, isNotEmpty);
      expect(suggestions.first.word, 'حکومت');
      expect(suggestions.first.distance, 1);
    });

    test('suggests correction for extra-letter typo', () {
      final checker = UrduSpellChecker();
      expect(checker.suggest('کتااب').map((s) => s.word), contains('کتاب'));
    });

    test('suggests correction for transposition typo', () {
      final checker = UrduSpellChecker();
      final suggestions = checker.suggest('حکوتم');
      expect(suggestions.map((s) => s.word), contains('حکومت'));
      expect(suggestions.firstWhere((s) => s.word == 'حکومت').distance, 1);
    });

    test('correct word gets no suggestions', () {
      expect(UrduSpellChecker().suggest('کتاب'), isEmpty);
    });

    test('personal dictionary: add, accept, suggest, remove', () {
      final checker = UrduSpellChecker();
      expect(checker.isCorrect('نگراں'), isFalse);
      checker.addToPersonalDictionary('نگراں');
      expect(checker.isCorrect('نگراں'), isTrue);
      expect(checker.personalDictionary, contains('نگراں'));
      expect(checker.suggest('نگران').map((s) => s.word), contains('نگراں'));
      expect(checker.removeFromPersonalDictionary('نگراں'), isTrue);
      expect(checker.isCorrect('نگراں'), isFalse);
    });

    test('checkText reports issue with position and suggestions', () {
      final checker = UrduSpellChecker();
      const text = 'کتااب حکومت کی ہے۔';
      final issues = checker.checkText(text);
      expect(issues, hasLength(1));
      expect(issues.single.word, 'کتااب');
      expect(text.substring(issues.single.start, issues.single.end), 'کتااب');
      expect(issues.single.suggestions.map((s) => s.word), contains('کتاب'));
    });

    test('edit distance basics', () {
      expect(editDistance('کتاب', 'کتاب'), 0);
      expect(editDistance('کتاب', 'کتااب'), 1);
      expect(editDistance('حکوتم', 'حکومت'), 1);
      expect(editDistance('', 'اب'), 2);
    });
  });

  group('summary and keywords', () {
    test('keywords rank the repeated topic first', () {
      final keywords = extractKeywords(article);
      expect(keywords, isNotEmpty);
      expect(keywords.first.word, normalizeUrdu('مہنگائی'));
      expect(keywords.first.count, greaterThanOrEqualTo(4));
    });

    test('summary is extractive, ordered, and drops the outlier', () {
      final summary = summarize(article, maxSentences: 2);
      expect(summary.sentences, hasLength(2));
      expect(
        summary.sentenceIndices,
        orderedEquals([...summary.sentenceIndices]..sort()),
      );
      for (final sentence in summary.sentences) {
        expect(article, contains(sentence));
        expect(sentence, isNot(contains('موسم')));
      }
    });

    test('short text summarizes to itself', () {
      final summary = summarize('ایک جملہ ہے۔', maxSentences: 3);
      expect(summary.sentences, ['ایک جملہ ہے۔']);
      expect(summarize('', maxSentences: 3).sentences, isEmpty);
    });
  });

  group('headline suggestions', () {
    test('suggestions are extractive clauses from the article', () {
      final result = suggestHeadlines(article);
      expect(result.headlines, isNotEmpty);
      expect(result.headlines.length, lessThanOrEqualTo(3));
      for (final headline in result.headlines) {
        expect(article, contains(headline));
        expect(tokenizeWords(headline).length, lessThanOrEqualTo(12));
      }
      for (final sub in result.subheadlines) {
        expect(article, contains(sub));
        expect(result.headlines, isNot(contains(sub)));
      }
    });

    test('empty article gives no suggestions', () {
      final result = suggestHeadlines('');
      expect(result.headlines, isEmpty);
      expect(result.subheadlines, isEmpty);
    });
  });

  group('auto-layout', () {
    double measure(String text, double size) => text.length * size * 0.5;

    test('auto-fit binary search finds largest fitting size', () {
      // 10 chars: width = 5 * size, so maxWidth 200 -> size 40.
      final size = autoFitFontSize(
        text: '0123456789',
        maxWidth: 200,
        measure: measure,
      );
      expect(size, 40);
    });

    test('auto-fit clamps to max and min', () {
      expect(
        autoFitFontSize(text: 'اب', maxWidth: 10000, measure: measure),
        72,
      );
      expect(
        autoFitFontSize(text: '0123456789', maxWidth: 10, measure: measure),
        10,
      );
    });

    test('column balancing splits evenly', () {
      final result = balanceColumns(
        paragraphHeights: [10, 10, 10, 10],
        columnCount: 2,
      );
      expect(result.columns, [
        [0, 1],
        [2, 3],
      ]);
      expect(result.columnHeights, [20, 20]);
      expect(result.imbalance, 0);
    });

    test('column balancing minimizes the tallest column (DP)', () {
      final result = balanceColumns(
        paragraphHeights: [30, 10, 10, 10],
        columnCount: 2,
      );
      expect(result.columns, [
        [0],
        [1, 2, 3],
      ]);
      expect(result.maxHeight, 30);
    });

    test('column balancing accounts for paragraph gap', () {
      final result = balanceColumns(
        paragraphHeights: [10, 10, 10],
        columnCount: 2,
        paragraphGap: 5,
      );
      expect(result.maxHeight, 25);
      expect(result.columns.expand((c) => c), [0, 1, 2]);
    });

    test('more columns than paragraphs yields empty columns', () {
      final result = balanceColumns(paragraphHeights: [10, 20], columnCount: 4);
      expect(result.columns, hasLength(4));
      expect(result.columnHeights, contains(0));
      expect(result.columns.expand((c) => c), [0, 1]);
    });

    test('estimated height wraps words greedily', () {
      // ایک دو تین = 10 chars on line 1, چار پانچ on line 2.
      expect(
        estimateTextHeight(
          'ایک دو تین چار پانچ',
          charsPerLine: 10,
          lineHeight: 20,
        ),
        40,
      );
      expect(estimateTextHeight('', charsPerLine: 10, lineHeight: 20), 0);
    });

    test('overflow ladder: fits', () {
      final d = decideOverflow(
        contentHeight: 90,
        availableHeight: 100,
        currentFontSize: 14,
      );
      expect(d.action, OverflowAction.fits);
    });

    test('overflow ladder: shrink font', () {
      final d = decideOverflow(
        contentHeight: 121,
        availableHeight: 100,
        currentFontSize: 20,
      );
      expect(d.action, OverflowAction.shrinkFont);
      expect(d.suggestedFontSize, closeTo(20 / 1.1, 0.01));
    });

    test('overflow ladder: tighten leading at minimum font', () {
      final d = decideOverflow(
        contentHeight: 130,
        availableHeight: 100,
        currentFontSize: 10,
        minFontSize: 9,
        currentLineHeightFactor: 1.6,
        minLineHeightFactor: 1.25,
      );
      expect(d.action, OverflowAction.tightenLeading);
      expect(d.suggestedFontSize, 9);
      expect(d.suggestedLineHeightFactor, 1.25);
    });

    test('overflow ladder: reduce spacing', () {
      final d = decideOverflow(
        contentHeight: 140,
        availableHeight: 100,
        currentFontSize: 10,
        minFontSize: 9,
        currentLineHeightFactor: 1.25,
        minLineHeightFactor: 1.25,
        paragraphSpacingHeight: 20,
      );
      expect(d.action, OverflowAction.reduceSpacing);
    });

    test('overflow ladder: add column', () {
      final d = decideOverflow(
        contentHeight: 180,
        availableHeight: 100,
        currentFontSize: 10,
        minFontSize: 9,
        currentLineHeightFactor: 1.25,
        minLineHeightFactor: 1.25,
        canAddColumn: true,
      );
      expect(d.action, OverflowAction.addColumn);
    });

    test('overflow ladder: truncate, else flow to next', () {
      final truncate = decideOverflow(
        contentHeight: 500,
        availableHeight: 100,
        currentFontSize: 14,
        canTruncate: true,
      );
      expect(truncate.action, OverflowAction.truncate);
      final flow = decideOverflow(
        contentHeight: 500,
        availableHeight: 100,
        currentFontSize: 14,
      );
      expect(flow.action, OverflowAction.flowToNext);
      expect(flow.overflowRatio, 5);
    });
  });

  group('facade', () {
    test('service bundles checker with personal dictionary', () {
      final service = TextIntelligenceService(personalDictionary: ['نگراں']);
      expect(service.spellCheck('نگراں کتاب'), isEmpty);
      expect(service.counts('ایک دو').words, 2);
      expect(service.find('کتاب کتاب', 'کتاب'), hasLength(2));
      expect(service.summary(article, maxSentences: 1).sentences, hasLength(1));
      expect(service.headlines(article).headlines, isNotEmpty);
    });
  });
}
