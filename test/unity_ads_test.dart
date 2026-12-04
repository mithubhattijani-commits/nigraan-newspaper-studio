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

  group('interstitial cap (max 1 per 2 hours)', () {
    final now = DateTime(2026, 12, 4, 12);

    test('pehli dafa allowed hai', () {
      expect(UnityAdsService.interstitialCapAllows(null, now), isTrue);
    });

    test('2 ghante ke andar blocked hai', () {
      final last = now.subtract(const Duration(hours: 1, minutes: 59));
      expect(UnityAdsService.interstitialCapAllows(last, now), isFalse);
    });

    test('2 ghante ke baad allowed hai', () {
      final last = now.subtract(const Duration(hours: 2));
      expect(UnityAdsService.interstitialCapAllows(last, now), isTrue);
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
