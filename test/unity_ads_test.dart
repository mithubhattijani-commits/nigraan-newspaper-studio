import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/config/ads_config.dart';
import 'package:nigraan_newspaper_studio/services/unity_ads_service.dart';

void main() {
  group('AdsConfig', () {
    test('testMode production hai (false)', () {
      expect(AdsConfig.testMode, isFalse);
    });

    test('placeholder IDs par ads configured nahi (fail-soft band)', () {
      // Real IDs dalne par ye test update karna hoga: phir
      // isConfigured true hona chahiye.
      final hasPlaceholder =
          AdsConfig.gameId.startsWith('PLACEHOLDER') ||
          AdsConfig.bannerPlacementId.startsWith('PLACEHOLDER') ||
          AdsConfig.interstitialPlacementId.startsWith('PLACEHOLDER');
      expect(AdsConfig.isConfigured, !hasPlaceholder);
    });
  });

  group('interstitial without frequency cap', () {
    test('app-open and PDF calls are safe in tests', () {
      UnityAdsService.showAppOpenInterstitial();
      UnityAdsService.maybeShowPdfInterstitial();
      UnityAdsService.maybeShowPdfInterstitial();
    });
  });

  testWidgets('banner placeholder IDs par zero-height hai', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(bottomNavigationBar: UnityBannerAdWidget()),
      ),
    );
    if (!AdsConfig.isConfigured) {
      expect(find.byType(UnityBannerAdWidget), findsOneWidget);
      expect(tester.getSize(find.byType(UnityBannerAdWidget)).height, 0);
    }
  });
}
