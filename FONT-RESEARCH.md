# Nigraan Newspaper Studio — Free/Open Urdu Font Bundle Research

Date: 2026-12-03  
Scope: Nastaliq + Naskh fonts that can legally be bundled in the Flutter Android app and embedded in exported newspaper PDFs. No code was changed for this research.

## Recommendation (bundle these)

| Priority | Font | Style | Best use in app | License | Bundle? |
|---|---|---|---|---|---|
| 1 | **Noto Nastaliq Urdu** | Nastaliq | Default Urdu body, headlines, masthead fallback | SIL OFL 1.1 | **Yes** |
| 2 | **Gulzar** | Nastaliq | Display/headline alternative, elegant Nastaliq look | SIL OFL 1.1 | **Yes** |
| 3 | **Noto Naskh Arabic** | Naskh | Small text, captions, tables, mixed Arabic/Urdu, UI fallback | SIL OFL 1.1 | **Yes** |
| 4 | **Scheherazade New** | Naskh | Optional classical Naskh, wide Arabic-script coverage | SIL OFL 1.1 | Optional |
| — | Awami Nastaliq | Nastaliq | Do not bundle for Flutter now | SIL OFL 1.1 | **No — Graphite-only** |
| — | Mehr Nastaliq Web | Nastaliq | Do not bundle until primary license is verified | Reported CC BY-SA 4.0 / unclear | **No for now** |
| — | Jameel Noori Nastaleeq / Kasheeda | Nastaliq | User-import only | No clear redistributable open license found | **No** |

**Smallest safe bundle:** Noto Nastaliq Urdu + Gulzar + Noto Naskh Arabic.  
**If APK size must be minimal:** Noto Nastaliq Urdu + Noto Naskh Arabic only; add Gulzar later as a headline style.

## Font notes

### 1. Noto Nastaliq Urdu — safest default
- Google/Noto Nastaliq designed for Urdu, with proper joining/ligatures and multiple weights/variable-font distribution.
- License: **SIL Open Font License 1.1**; commercial app use, embedding, modification and redistribution are allowed under OFL terms; the font itself must not be sold alone.
- Newspaper fit: best default for Urdu headlines and body because Urdu readers expect Nastaliq. Test line-height carefully: Nastaliq needs taller line boxes than Latin/Naskh or marks/ascenders can clip.
- Source: https://everythingfonts.com/font/noto-nastaliq-urdu
- Source: https://pypi.org/project/fontpkg-noto-nastaliq-urdu/

### 2. Gulzar — second Nastaliq style
- Contemporary Urdu Nasta'liq with matching Latin; single Regular style in Google Fonts distribution.
- License: **SIL Open Font License 1.1**, copyright Gulzar Project Authors.
- Newspaper fit: good alternate headline/display face and readable Nastaliq text face; because it has one weight, use size/color/outline/shadow/background-bar styles for headline hierarchy rather than relying on bold.
- Source: https://fontsource.org/fonts/gulzar/about
- Source: https://www.fontarray.com/font/google-gulzar

### 3. Noto Naskh Arabic — Naskh workhorse
- Naskh family with Regular/Medium/SemiBold/Bold or variable weight distribution; broad Arabic-script coverage including Urdu-specific letters.
- License: **SIL Open Font License 1.1**.
- Newspaper fit: captions, small columns, tables, prayer-time/info boxes, Arabic quotations, and fallback where Nastaliq is too tall for dense small text.
- Source: https://www.fontarray.com/font/google-noto-naskh-arabic
- Source: https://justfreefonts.com/fonts/noto-naskh-arabic/

### 4. Scheherazade New — optional Naskh
- Traditional Naskh from SIL with very wide Arabic-script coverage and Urdu support; multiple weights in current releases.
- License: **SIL Open Font License 1.1**.
- Newspaper fit: optional classical/book-style Naskh. Add only if users ask for more Naskh variety; otherwise Noto Naskh Arabic is enough.
- Source: https://software.sil.org/scheherazade/developer/
- Source: https://nuqta-design.pages.dev/fonts/scheherazade-new/

## Do not bundle / caution

### Awami Nastaliq — open license, wrong rendering tech for Flutter
- License is OFL and it supports Urdu plus other South Asian languages, with multiple weights.
- Blocker: it is **Graphite-only** and does not support OpenType rendering. Flutter/Android text shaping is OpenType/HarfBuzz-based, so Awami may shape incorrectly in the app/PDF pipeline. Do not bundle unless a real Flutter + PDF shaping test passes.
- Source: https://ctan.org/tex-archive/fonts/awami?lang=en
- Source: https://software.sil.org/awami/developer/

### Mehr Nastaliq Web — license not clean enough
- Some sources report CC BY-SA 4.0, while other checks could not verify a commercial-use license from a primary source.
- CC BY-SA also adds attribution/share-alike obligations that are less convenient than OFL for an app bundle. Avoid until the original license file/source is verified.
- Source: https://ismailblogger.com/tools/urdu-keyboard/
- Source: https://urdufontss.net/mehr-nastaliq-font-download/

### Jameel Noori Nastaleeq / Kasheeda — familiar, but not safe to bundle
- Very common in Urdu newspapers/InPage workflows, but research did not find a clear official redistributable open license for bundling inside a commercial app. Sources conflict: freeware/personal use, free for Urdu lovers, or unverified.
- Safe route: keep the existing **custom font import** so a user who legally has the font can add it themselves; do not ship the font file in the APK.
- Source: https://treeet.com/urdu-font-generator/
- Source: https://www.urdu-nigaar.com/urdu-fonts/jameel-noori-nastaleeq/
- Source: https://jameelnoori.com/jameel-noori-nastaleeq-regular-download-urdu-font/

## OFL bundle rules to follow
For OFL fonts bundled in the app:
1. Keep each font's copyright notice and OFL license text with the font files / app licenses screen.
2. Do not sell the font files by themselves; selling/bundling the app is allowed.
3. If a font is modified/subsetted, follow OFL conditions, including Reserved Font Name rules if the specific font declares one.
4. Prefer unmodified upstream files from Google Fonts/Noto/SIL to keep provenance clean.
5. Record exact font version, source URL, file hashes, and license file in the repo when fonts are added.

## Flutter/PDF implementation notes for later
- Prefer **static TTF weights** over variable fonts until Flutter + the PDF library are tested with variable Nastaliq shaping and weight selection.
- Test these strings in app canvas and exported PDF before release: بڑی خبر، ٹھیک ہے، ڑ، ے، ھ، ؤ، ى، ۱۲۳۴۵، mixed Urdu + English + numbers, long headline wrapping, justified columns.
- Give Nastaliq text extra line-height; do not reuse Latin line-height defaults.
- Embed the same bundled font in PDF export; device fallback fonts will not match print output.
- Keep custom font import for licensed user fonts such as Jameel, but label it clearly as user-supplied.
