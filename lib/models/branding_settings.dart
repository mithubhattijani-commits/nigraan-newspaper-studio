import 'project.dart';

/// Newspaper masthead / branding defaults, persisted via SharedPreferences
/// (see SettingsScreen). Applied to new projects.
class BrandingSettings {
  const BrandingSettings({
    this.newspaperName = 'روزنامہ نگراں',
    this.newspaperNameEn = 'Roznama Nigraan',
    this.tagline = 'عوام کی آواز',
    this.publisher = 'Nigraan TV',
    this.editor = '',
    this.contact = '',
    this.website = 'nigraantv.xyz',
    this.edition = '',
    this.date = '',
    this.issueNumber = '',
    this.price = '',
  });

  final String newspaperName, newspaperNameEn, tagline, publisher;
  final String editor, contact, website, edition, date, issueNumber, price;

  static const defaults = BrandingSettings();

  BrandingSettings copyWith({
    String? newspaperName,
    String? newspaperNameEn,
    String? tagline,
    String? publisher,
    String? editor,
    String? contact,
    String? website,
    String? edition,
    String? date,
    String? issueNumber,
    String? price,
  }) => BrandingSettings(
    newspaperName: newspaperName ?? this.newspaperName,
    newspaperNameEn: newspaperNameEn ?? this.newspaperNameEn,
    tagline: tagline ?? this.tagline,
    publisher: publisher ?? this.publisher,
    editor: editor ?? this.editor,
    contact: contact ?? this.contact,
    website: website ?? this.website,
    edition: edition ?? this.edition,
    date: date ?? this.date,
    issueNumber: issueNumber ?? this.issueNumber,
    price: price ?? this.price,
  );

  Map<String, String> toMap() => {
    'newspaperName': newspaperName,
    'newspaperNameEn': newspaperNameEn,
    'tagline': tagline,
    'publisher': publisher,
    'editor': editor,
    'contact': contact,
    'website': website,
    'edition': edition,
    'date': date,
    'issueNumber': issueNumber,
    'price': price,
  };

  factory BrandingSettings.fromMap(Map<String, String?> m) => BrandingSettings(
    newspaperName: m['newspaperName'] ?? defaults.newspaperName,
    newspaperNameEn: m['newspaperNameEn'] ?? defaults.newspaperNameEn,
    tagline: m['tagline'] ?? defaults.tagline,
    publisher: m['publisher'] ?? defaults.publisher,
    editor: m['editor'] ?? '',
    contact: m['contact'] ?? '',
    website: m['website'] ?? defaults.website,
    edition: m['edition'] ?? '',
    date: m['date'] ?? '',
    issueNumber: m['issueNumber'] ?? '',
    price: m['price'] ?? '',
  );

  /// Stamp these branding values onto a project (mutates and returns it).
  NewspaperProject applyTo(NewspaperProject p) {
    p.newspaperName = newspaperName;
    p.tagline = tagline;
    p.publisher = publisher;
    p.editor = editor;
    p.contact = contact;
    p.website = website;
    p.edition = edition;
    if (date.isNotEmpty) p.date = date;
    p.issueNumber = issueNumber;
    p.price = price;
    return p;
  }
}
