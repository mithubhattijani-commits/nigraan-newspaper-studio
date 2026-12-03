# Khabar Paste Auto-Design — Audit + Implementation

Date: 2026-12-03. Rule followed: existing preserved, only add/strengthen.
No build/deploy in this task.

## Audit: what existed before

- `PageDesignerScreen._pasteNews`: clipboard (or manual dialog only when
  clipboard empty) → first line ≤90 chars = headline, rest = body,
  full-width lead headline + fixed-height body, then manual linked
  columns auto-split 2/3 by width with baqia pages.
- Separate, unconnected pieces: headline hierarchy sheet
  (Super Lead/Lead/Heading/Sub-head/Black-bar/Kicker+Deck),
  front-page auto layout, red breaking text-style preset,
  highlight modes, summary/headline suggestions in
  `text_intelligence_service.dart`.

## Missing / weak (found)

1. No sub-headline or summary extraction in paste; second line and
   lead paragraph were buried in body columns.
2. No layout choice at paste time: no single column (always 2/3),
   no featured/small/breaking/highlight variants, no photo/no-photo
   variant. Clipboard text inserted immediately with no review.
3. Content damage: blank lines/paragraph breaks stripped
   (`where(nonEmpty).join('\n')`); a lone/long first line produced an
   invented placeholder headline (`یہاں سرخی لکھیں`) that could reach
   PDF; fixed body height regardless of story length.
4. Dialog controller disposed before exit animation finished
   ("used after disposed" error).
5. Empty photo placeholder overflowed short boxes (RenderFlex).

## Implemented

New pure service `lib/services/khabar_paste_service.dart`
(parse + layout, no Flutter), wired into `_pasteNews`:

- **Parse** `parseKhabar`: headline / sub-headline / summary / body.
  Explicit labels win (`سرخی:` `ذیلی سرخی:` `خلاصہ:` `Headline:`
  `Summary:` …); otherwise heuristics — first short line headline,
  next short non-sentence line sub-headline (a short first body
  sentence ending `۔` is never stolen), next short paragraph
  summary only when another paragraph follows.
- **Content preserve**: every pasted word appears exactly once, in
  order; only recognised labels and outer blank lines are removed;
  paragraph breaks and inner line breaks kept; summary is never
  copied out of/duplicated in the body; no placeholder headline is
  invented (missing headline/body reported as warnings + snack).
- **Layout styles** (composable, chosen in the paste dialog):
  - Darja: **Featured** (full width, biggest headline, double-rule
    box, summary deck), **Standard** (previous lead look),
    **Small** (narrow right-anchored module, smaller type),
    **Breaking** (red `بریکنگ نیوز` tag + white-on-red headline),
    **Highlight** (yellow headline bar, highlighted summary/body
    with yellow border).
  - Columns: **Single 1 / Double 2 / Multi 3** (service allows 4),
    RTL first column rightmost, linked `linkGroup`/`linkOrder`
    with full text on order 0 — same mechanism as manual
    Columns/Baqia, so display/PDF/baqia keep working. Default
    columns suggested from story length, editor can override.
  - **Photo box / Bina photo**: image placeholder (empty caption)
    full-width above body for Featured/Small/Single, left side with
    body beside it otherwise; no-image gives body the full width.
  - Headline `hierarchy` extra set per darja, so Front-page Auto
    Layout ranks pasted stories with no extra wiring. Style
    metadata (`khabarStyle/khabarColumns/khabarWithImage/khabarGroup`)
    stored in `extra`, survives JSON save/templates.
- **Overflow/baqia**: body height fitted to content and page;
  overflow reported, continuation boxes + `بقیہ` tags added on next
  page(s) (guard 3, same as before), single-column stories link
  only when baqia is actually needed. Undo snapshot taken once,
  before adding — one Undo removes the whole story.
- Dialog now always shows the paste text (clipboard prefilled) with
  darja/columns/photo chips before applying; controller dispose
  delayed past the exit animation; photo placeholder wrapped in
  `FittedBox(scaleDown)` so short boxes no longer overflow.
- Untouched: manual Columns/Baqia tool, hierarchy sheet, auto
  layout, templates, PDF export, element model/schema.

## Tests

- `test/khabar_paste_service_test.dart` (21 tests): parse splits,
  Urdu/English labels, word-for-word preservation, paragraph/CRLF
  handling, no placeholder, no summary duplication, sub-headline
  not stolen, column suggestion; every darja's styling, content
  exactly once per style; single/double/multi counts + RTL order +
  linked slices reconstruct body; image vs no-image geometry;
  featured photo above body; A4 bounds; overflow reporting; JSON
  round-trip of style metadata.
- `test/khabar_paste_widget_test.dart`: real dialog — all chips
  present, Breaking+Single+Photo box applied to the project
  (headline/deck/summary/body/photo box verified).
- Results: targeted tests pass; `flutter analyze` on the 4 touched
  files: no issues. Full suite: 268 passed, 1 timeout
  (`pdf_export_screen_test` raster test under parallel load;
  passes alone in ~1s — unrelated to this change).

## Known limits (honest)

- Sub/summary detection is heuristic when unlabelled; labels give
  exact control. A short lead paragraph followed by more text is
  styled as summary (moved, not duplicated).
- Story still starts below the masthead (previous behaviour);
  on a seeded/template page it overlays the lead area — editor
  moves/deletes as before. Free-slot placement not added.
- Photo box is an empty placeholder; editor taps it to add the
  photo and writes the caption (existing photo tool).
- Baqia continuation capped at 3 extra pages (previous guard);
  extremely long stories still report overflow in the snack path
  only via baqia page note.
