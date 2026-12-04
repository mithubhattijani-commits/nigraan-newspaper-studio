/// Unity Ads IDs for Nigraan Newspaper Studio.
///
/// Real IDs Unity Dashboard ke Newspaper Studio project se hain.
/// Kisi doosri app (Doner/Jaani/Broadcasting) ki IDs yahan reuse na karen.
class AdsConfig {
  AdsConfig._();

  /// Unity Ads Game ID (Android).
  static const String gameId = '800487777';

  /// Banner placement ID.
  static const String bannerPlacementId = 'BP_Banner_Android';

  /// Interstitial placement ID.
  static const String interstitialPlacementId = 'BP_Interstitial_Android';

  /// Production mode: real ads serve honge (test ads nahi).
  static const bool testMode = false;

  /// True sirf jab teeno IDs real hon (placeholder na hon).
  static bool get isConfigured =>
      !gameId.startsWith('PLACEHOLDER') &&
      !bannerPlacementId.startsWith('PLACEHOLDER') &&
      !interstitialPlacementId.startsWith('PLACEHOLDER');
}
