import 'package:flutter/material.dart';

import '../models/project.dart';
import '../services/layout_assistant_service.dart';

/// "AI generator" screen — honest version.
///
/// There is NO AI backend connected and NO API key is stored in this app.
/// What actually runs here is local, offline, rule-based layout help:
///   * headline suggestion = the first line of each pasted article (verbatim),
///   * category guess from keywords in the pasted text,
///   * column allocation, headline size and box heights from the
///     layout assistant (measured from the pasted text, page-size
///     aware — no fixed clip heights, no overlap with existing boxes),
///   * overflow / typography warnings.
/// News is never invented: only text the editor pasted is used, word for
/// word, and nothing is applied to the project until the editor approves.
class AiGeneratorScreen extends StatefulWidget {
  const AiGeneratorScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<AiGeneratorScreen> createState() => _AiGeneratorScreenState();
}

class _ArticlePlan {
  _ArticlePlan({
    required this.headline,
    required this.body,
    required this.category,
    required this.suggestion,
    required this.warnings,
  });

  final String headline;
  final String body;
  String category;
  final LayoutSuggestion suggestion;
  int get columns => suggestion.columns;
  final List<String> warnings;
}

class _AiGeneratorScreenState extends State<AiGeneratorScreen> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _backendUrl = TextEditingController();

  List<_ArticlePlan> _plans = [];
  bool _editorApproved = false;

  static const List<String> categories = [
    'Local',
    'Pakistan',
    'World',
    'Sports',
    'Business',
    'Entertainment',
    'Health',
    'Education',
    'Crime',
    'Weather',
    'General',
  ];

  /// Keyword → category. English + Roman Urdu + Urdu script, matched
  /// case-insensitively against the pasted text only.
  static const Map<String, List<String>> _keywords = {
    'Sports': [
      'cricket',
      'match',
      'wicket',
      'goal',
      'football',
      'کھیل',
      'کرکٹ',
      'میچ',
      'khel',
    ],
    'Business': [
      'market',
      'stock',
      'rupee',
      'dollar',
      'price',
      'کاروبار',
      'منڈی',
      'روپیہ',
      'karobar',
      'mehngai',
      'مہنگائی',
    ],
    'Weather': [
      'rain',
      'weather',
      'storm',
      'بارش',
      'موسم',
      'barish',
      'garmi',
      'گرمی',
      'sardi',
      'سردی',
    ],
    'Health': [
      'hospital',
      'doctor',
      'disease',
      'vaccine',
      'ہسپتال',
      'صحت',
      'sehat',
      'bemari',
      'بیماری',
    ],
    'Education': [
      'school',
      'college',
      'university',
      'exam',
      'تعلیم',
      'اسکول',
      'taleem',
      'imtihan',
      'امتحان',
    ],
    'Crime': [
      'police',
      'arrest',
      'theft',
      'murder',
      'پولیس',
      'گرفتار',
      'چوری',
      'giraftar',
      'qatal',
      'قتل',
    ],
    'Entertainment': [
      'film',
      'drama',
      'actor',
      'music',
      'فلم',
      'ڈرامہ',
      'adakar',
    ],
    'World': [
      'america',
      'china',
      'india',
      'united nations',
      'دنیا',
      'امریکا',
      'bharat',
      'بھارت',
    ],
    'Pakistan': [
      'pakistan',
      'islamabad',
      'lahore',
      'karachi',
      'پاکستان',
      'اسلام آباد',
      'لاہور',
      'کراچی',
      'wazir',
      'وزیر',
      'hukumat',
      'حکومت',
    ],
    'Local': [
      'mohalla',
      'bazaar',
      'union council',
      'محلہ',
      'بازار',
      'علاقہ',
      'ilaqa',
    ],
  };

  @override
  void dispose() {
    _input.dispose();
    _backendUrl.dispose();
    super.dispose();
  }

  String _categorize(String text) {
    final lower = text.toLowerCase();
    String best = 'General';
    int bestScore = 0;
    _keywords.forEach((category, words) {
      int score = 0;
      for (final w in words) {
        if (lower.contains(w.toLowerCase())) score++;
      }
      if (score > bestScore) {
        bestScore = score;
        best = category;
      }
    });
    return best;
  }

  void _analyze() {
    final raw = _input.text.trim();
    // Articles separated by a line containing only ---
    final chunks = raw
        .split(RegExp(r'^\s*---\s*$', multiLine: true))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();

    final plans = <_ArticlePlan>[];
    // Measure against the real target page (broadsheet != A4 columns).
    final page = (widget.project?.pages.isNotEmpty ?? false)
        ? widget.project!.pages.first
        : null;
    for (final chunk in chunks) {
      final lines = chunk.split('\n');
      final headline = lines.first.trim(); // verbatim first line
      final body = lines.skip(1).join('\n').trim();
      final suggestion = suggestLayout(
        pageWidth: page?.width ?? PageSizes.a4.width,
        pageHeight: page?.height ?? PageSizes.a4.height,
        headline: headline,
        body: body,
        hasPhoto: true, // photo placement hint shown with the plan
      );
      plans.add(
        _ArticlePlan(
          headline: headline,
          body: body,
          category: _categorize(chunk),
          suggestion: suggestion,
          warnings: suggestion.warnings,
        ),
      );
    }
    setState(() {
      _plans = plans;
      _editorApproved = false; // approval resets on every new analysis
    });
    if (plans.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paste the article text first.')),
      );
    }
  }

  void _apply() {
    final project = widget.project;
    if (project == null || !_editorApproved || _plans.isEmpty) return;
    if (project.pages.isEmpty) {
      project.pages.add(NewspaperPage(id: 'page-1'));
    }
    final page = project.pages.first;
    // Start below existing content (masthead/stories) instead of
    // stacking at y=24 over them; RTL stories hug the right margin.
    var y = 24.0;
    for (final e in page.elements) {
      if (e.extra['hidden'] == true) continue;
      final bottom = e.y + e.height + 12;
      if (bottom > y) y = bottom;
    }
    var overflowed = 0;
    for (final plan in _plans) {
      final sug = plan.suggestion;
      final x = page.width - 24 - sug.storyWidth;
      page.elements.add(
        PageElement(
          id: 'hl-${DateTime.now().microsecondsSinceEpoch}-${plan.hashCode}',
          type: 'headline',
          text: plan.headline, // editor's own words, verbatim
          x: x,
          y: y,
          width: sug.storyWidth,
          height: sug.headlineHeight,
          fontSize: sug.headlineFontSize,
          fontWeight: 700,
          lineHeight: 1.5,
          extra: {'category': plan.category, 'columns': plan.columns},
        ),
      );
      y += sug.headlineHeight + 10;
      if (plan.body.isNotEmpty) {
        page.elements.add(
          PageElement(
            id: 'tx-${DateTime.now().microsecondsSinceEpoch}-${plan.hashCode}',
            type: 'text',
            text: plan.body, // editor's own words, verbatim
            x: x,
            y: y,
            width: sug.storyWidth,
            // Real needed height: text is never silently clipped;
            // if it runs past the page the editor is told (baqia).
            height: sug.bodyHeight,
            fontSize: sug.bodyFontSize,
            extra: {'category': plan.category, 'columns': plan.columns},
          ),
        );
        y += sug.bodyHeight + 16;
      }
      if (y > page.height - 24) overflowed++;
    }
    project.touch();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_plans.length} article(s) applied to "${page.name}".'
          '${overflowed > 0 ? ' $overflowed story/stories run past the page — move the continuation to another page; no text was cut.' : ''} '
          'Do not publish without editor review.',
        ),
      ),
    );
    setState(() => _editorApproved = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final project = widget.project;
    return Scaffold(
      appBar: AppBar(title: const Text('AI Layout Helper')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: theme.colorScheme.tertiaryContainer,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'To be clear: the AI backend is NOT connected yet, and no '
                'API key is saved in the app. The tool below uses only '
                'offline local rules — headline = first line of the article, '
                'category = keywords, columns = based on length. '
                'News is never made up; only the text you paste '
                'is used.',
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _input,
            minLines: 6,
            maxLines: 14,
            decoration: const InputDecoration(
              labelText: 'Paste articles',
              hintText:
                  'First line is the headline.\nRemaining lines are the body.\n'
                  'Put --- on its own line between two articles.',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _analyze,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Create local layout plan'),
          ),
          if (_plans.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Layout plan (${_plans.length} article)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (int i = 0; i < _plans.length; i++)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          _plans[i].headline,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text('Category: '),
                          DropdownButton<String>(
                            value: _plans[i].category,
                            items: categories
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => setState(
                              () => _plans[i].category = v ?? 'General',
                            ),
                          ),
                          const SizedBox(width: 16),
                          Chip(label: Text('${_plans[i].columns} column')),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Assistant: headline '
                        '${_plans[i].suggestion.headlineFontSize.round()}pt '
                        '(${_plans[i].suggestion.headlineLines} line), '
                        'body ~${_plans[i].suggestion.bodyHeight.round()} '
                        'units tall'
                        '${_plans[i].suggestion.photoRect != null ? ', photo space ${_plans[i].suggestion.photoRect!.width.round()}x${_plans[i].suggestion.photoRect!.height.round()} (left side, caption ${_plans[i].suggestion.captionHeight.round()})' : ''}. '
                        'The text was not changed at all.',
                      ),
                      for (final w in _plans[i].warnings)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.warning_amber_outlined,
                                size: 18,
                                color: theme.colorScheme.error,
                              ),
                              const SizedBox(width: 6),
                              Expanded(child: Text(w)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            CheckboxListTile(
              value: _editorApproved,
              onChanged: (v) => setState(() => _editorApproved = v ?? false),
              title: const Text(
                'Editor approval: I have read every headline and text; '
                'this is my own news and it can go on the page.',
              ),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
            FilledButton.icon(
              onPressed: (project == null || !_editorApproved) ? null : _apply,
              icon: const Icon(Icons.publish_outlined),
              label: Text(
                project == null
                    ? 'No project open — cannot apply'
                    : 'Apply to page',
              ),
            ),
          ],
          const SizedBox(height: 28),
          Text(
            'AI provider config (future)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _backendUrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Backend URL (URL only — never a key here)',
              hintText: 'https://your-server.example/ai',
              border: OutlineInputBorder(),
              helperText:
                  'The API key is not stored in the app. If AI is added later, '
                  'the key will stay only on your server.',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'The AI backend is not connected — this field is only for '
                    'configuration; no request was sent.',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.cloud_off_outlined),
            label: const Text('Backend status'),
          ),
        ],
      ),
    );
  }
}
