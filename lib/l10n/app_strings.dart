import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App language: English is primary/default, Urdu is the second option.
/// Persisted locally; changing it rebuilds MaterialApp immediately.
abstract final class AppLanguage {
  static const _key = 'app_language';
  static final ValueNotifier<Locale> locale = ValueNotifier(const Locale('en'));

  static bool get isUrdu => locale.value.languageCode == 'ur';

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getString(_key);
      locale.value = Locale(code == 'ur' ? 'ur' : 'en');
    } catch (_) {
      locale.value = const Locale('en');
    }
  }

  static Future<void> set(Locale next) async {
    locale.value = Locale(next.languageCode == 'ur' ? 'ur' : 'en');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, locale.value.languageCode);
    } catch (_) {}
  }

  static Future<void> toggle() => set(Locale(isUrdu ? 'en' : 'ur'));
}

/// Small, dependency-free string table for the app shell and main
/// screens. Deep editor tool labels are English by default in code;
/// Urdu is available for the primary navigation/home/settings flow.
abstract final class AppStrings {
  static String tr(String key, [Locale? locale]) {
    final urdu = (locale ?? AppLanguage.locale.value).languageCode == 'ur';
    return (urdu ? _ur[key] : _en[key]) ?? _en[key] ?? key;
  }

  static const _en = <String, String>{
    'app_name': 'Nigraan Newspaper Studio',
    'home': 'Home',
    'create': 'Create',
    'projects': 'Projects',
    'export': 'Export',
    'tools': 'Tools',
    'current_project': 'Current Project',
    'no_project': 'No project yet',
    'no_project_hint': 'Tap Write News and a project will be created.',
    'open': 'Open',
    'write_news': 'Write News',
    'urdu_composing': 'Urdu Composing',
    'add_photo': 'Add Photo',
    'page_designer': 'Page Designer',
    'templates': 'Templates',
    'headline_style': 'Headline Style',
    'masthead_maker': 'Masthead Maker',
    'pdf_export': 'PDF Export',
    'newspaper_cutting': 'Newspaper Cutting',
    'pro_tools': 'Pro Tools',
    'my_projects': 'My Projects',
    'settings': 'Settings',
    'page_manager': 'Page Manager',
    'write_news_desc': 'Paste news, page auto-designs',
    'urdu_composing_desc': 'Type Urdu news yourself',
    'add_photo_desc': 'Add and edit a photo',
    'page_designer_desc': 'Design the newspaper page',
    'templates_desc': 'Ready newspaper layouts',
    'headline_style_desc': 'Design big headlines',
    'masthead_maker_desc': 'Make newspaper name plate',
    'pdf_export_desc': 'Make print-ready PDF',
    'newspaper_cutting_desc': 'Make news cutting image',
    'pro_tools_desc': 'OCR, translate and more',
    'my_projects_desc': 'Open saved newspapers',
    'settings_desc': 'Language and app settings',
    'page_manager_desc': 'Add and arrange pages',
    'new_newspaper_desc': 'Start a new newspaper',
    'new_newspaper': 'New Newspaper',
    'recent_projects': 'Recent Projects',
    'see_all': 'See all',
    'no_saved_projects': 'No saved projects.',
    'current': 'Current',
    'delete_project': 'Delete project',
    'delete_project_confirm': 'will be permanently deleted.',
    'cancel': 'Cancel',
    'delete': 'Delete',
    'create_newspaper': 'Create your newspaper',
    'create_hint': 'Follow the three steps in order.',
    'step': 'Step',
    'next_step': 'Next step',
    'step1_title': 'Write / paste news',
    'step1_subtitle': 'Paste a news story and the page is designed for you',
    'step1_small': 'Write with Urdu Composing',
    'step2_title': 'Add a photo',
    'step2_subtitle': 'Optional — crop, enhance and caption',
    'step3_title': 'Design page / PDF',
    'step3_subtitle': 'Review or change the page design, then make the PDF',
    'step3_small': 'Make PDF directly (A3/A4)',
    'suggestion_start': 'Start with Step 1 and write or paste your news.',
    'suggestion2': 'Next: Step 2, add a photo. No photo? Go to Step 3.',
    'suggestion3': 'Next: Step 3, design the page / make the PDF.',
    'suggestion_done': 'All steps are done. Use Step 3 to make the PDF again.',
    'export_title': 'Export & Share',
    'export_hint': 'PDF, cutting image and page tools.',
    'projects_hint': 'Open, create or delete projects.',
    'check_updates': 'Check for updates',
    'language': 'Language',
    'english': 'English',
    'urdu': 'Urdu',
    'project_created': 'A new project was created so your work is saved.',
    'project_title': 'Project title',
    'rename': 'Rename',
    'duplicate': 'Duplicate',
    'save': 'Save',
  };

  static const _ur = <String, String>{
    'app_name': 'نگراں نیوز پیپر اسٹوڈیو',
    'home': 'ہوم',
    'create': 'بنائیں',
    'projects': 'پراجیکٹس',
    'export': 'ایکسپورٹ',
    'tools': 'ٹولز',
    'current_project': 'موجودہ پراجیکٹ',
    'no_project': 'ابھی کوئی پراجیکٹ نہیں',
    'no_project_hint': 'خبر لکھیں دبائیں، پراجیکٹ خود بن جائے گا۔',
    'open': 'کھولیں',
    'write_news': 'خبر لکھیں',
    'urdu_composing': 'اردو کمپوزنگ',
    'add_photo': 'فوٹو لگائیں',
    'page_designer': 'پیج ڈیزائنر',
    'templates': 'ٹیمپلیٹس',
    'headline_style': 'ہیڈ لائن اسٹائل',
    'masthead_maker': 'پیشانی میکر',
    'pdf_export': 'پی ڈی ایف ایکسپورٹ',
    'newspaper_cutting': 'اخبار کٹنگ',
    'pro_tools': 'پرو ٹولز',
    'my_projects': 'میرے پراجیکٹس',
    'settings': 'سیٹنگز',
    'page_manager': 'پیج مینیجر',
    'write_news_desc': 'خبر پیسٹ کریں، صفحہ خود بنے گا',
    'urdu_composing_desc': 'خود اردو خبر لکھیں',
    'add_photo_desc': 'فوٹو لگائیں اور ٹھیک کریں',
    'page_designer_desc': 'اخبار کا صفحہ بنائیں',
    'templates_desc': 'تیار اخبار ڈیزائن',
    'headline_style_desc': 'بڑی ہیڈ لائن بنائیں',
    'masthead_maker_desc': 'اخبار کی پیشانی بنائیں',
    'pdf_export_desc': 'چھپائی کے لیے پی ڈی ایف',
    'newspaper_cutting_desc': 'خبر کی کٹنگ تصویر',
    'pro_tools_desc': 'او سی آر، ترجمہ اور مزید',
    'my_projects_desc': 'محفوظ اخبار کھولیں',
    'settings_desc': 'زبان اور ایپ سیٹنگز',
    'page_manager_desc': 'صفحے شامل اور ترتیب دیں',
    'new_newspaper_desc': 'نیا اخبار شروع کریں',
    'new_newspaper': 'نیا اخبار',
    'recent_projects': 'حالیہ پراجیکٹس',
    'see_all': 'سب دیکھیں',
    'no_saved_projects': 'کوئی پراجیکٹ محفوظ نہیں ہے۔',
    'current': 'موجودہ',
    'delete_project': 'پراجیکٹ حذف کریں',
    'delete_project_confirm': 'ہمیشہ کے لیے حذف ہو جائے گا۔',
    'cancel': 'منسوخ',
    'delete': 'حذف کریں',
    'create_newspaper': 'اپنا اخبار بنائیں',
    'create_hint': 'تین مراحل ترتیب سے مکمل کریں۔',
    'step': 'مرحلہ',
    'next_step': 'اگلا مرحلہ',
    'step1_title': 'خبر لکھیں / پیسٹ کریں',
    'step1_subtitle': 'خبر پیسٹ کریں، صفحہ خود تیار ہو جائے گا',
    'step1_small': 'اردو کمپوزنگ سے لکھیں',
    'step2_title': 'فوٹو لگائیں',
    'step2_subtitle': 'اختیاری — کراپ، بہتری اور کیپشن',
    'step3_title': 'صفحہ بنائیں / پی ڈی ایف',
    'step3_subtitle': 'صفحے کا ڈیزائن دیکھیں یا بدلیں، پھر پی ڈی ایف بنائیں',
    'step3_small': 'براہ راست پی ڈی ایف بنائیں (A3/A4)',
    'suggestion_start': 'مرحلہ 1 سے شروع کریں اور خبر لکھیں یا پیسٹ کریں۔',
    'suggestion2':
        'اگلا: مرحلہ 2، فوٹو لگائیں۔ فوٹو نہ ہو تو مرحلہ 3 پر جائیں۔',
    'suggestion3': 'اگلا: مرحلہ 3، صفحہ بنائیں / پی ڈی ایف۔',
    'suggestion_done': 'تمام مراحل مکمل ہیں۔ پی ڈی ایف دوبارہ بنانے کے لیے مرحلہ 3 استعمال کریں۔',
    'export_title': 'ایکسپورٹ اور شیئر',
    'export_hint': 'پی ڈی ایف، کٹنگ تصویر اور صفحے کے ٹولز۔',
    'projects_hint': 'پراجیکٹ کھولیں، بنائیں یا حذف کریں۔',
    'check_updates': 'اپڈیٹ دیکھیں',
    'language': 'زبان',
    'english': 'English',
    'urdu': 'اردو',
    'project_created': 'کام محفوظ رکھنے کے لیے نیا پراجیکٹ بنا لیا گیا ہے۔',
    'project_title': 'پراجیکٹ کا عنوان',
    'rename': 'نام بدلیں',
    'duplicate': 'نقل بنائیں',
    'save': 'محفوظ کریں',
  };
}

extension AppStringsContext on BuildContext {
  String tr(String key) => AppStrings.tr(key, Localizations.localeOf(this));
}
