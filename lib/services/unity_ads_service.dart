// Unity Ads service for Nigraan Newspaper Studio (Doner pattern).
//
// - IDs lib/config/ads_config.dart mein hain (real IDs).
//   Jab tak real IDs nahi dalte, ads bilkul band hain — fail-soft:
//   init no-op, banner zero-height, interstitial kabhi nahi.
// - testMode = false (production): real IDs ke baad real ads.
// - Banner: Home ke neeche, load na ho to jagah nahi gherata.
// - Interstitial: app open par har cold start mein ek dafa aur
//   har PDF complete/share/print ke baad. User requirement par
//   koi frequency cap nahi hai.
// - Har show best-effort hai: fail load/show silent no-op hai,
//   kabhi error dialog nahi, kabhi navigation block nahi.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

import '../config/ads_config.dart';

class UnityAdsService {
  UnityAdsService._();

  static bool _initialized = false;
  static bool _initFailed = false;
  static bool _initStarted = false;
  static bool _interstitialLoading = false;

  /// App-open interstitial cold start mein sirf ek dafa try hota hai.
  static bool _appOpenTried = false;
  static bool _appOpenRetried = false;

  static bool get isInitialized => _initialized;

  /// Widget tests mein platform-view banner/timer nahi chalana.
  static bool get _isTest => Platform.environment.containsKey('FLUTTER_TEST');

  /// SDK init. App startup par ek dafa call karen; dobara calls
  /// no-op hain. Kabhi throw nahi karta, startup block nahi karta.
  /// Placeholder IDs par foran wapas aa jata hai (ads band).
  static Future<void> init() async {
    if (!AdsConfig.isConfigured || _isTest) return;
    if (_initialized || _initFailed || _initStarted) return;
    _initStarted = true;
    try {
      final completer = Completer<void>();
      UnityAds.init(
        gameId: AdsConfig.gameId,
        testMode: AdsConfig.testMode,
        onComplete: () {
          _initialized = true;
          if (!completer.isCompleted) completer.complete();
        },
        onFailed: (error, message) {
          _initFailed = true;
          if (!completer.isCompleted) completer.complete();
        },
      );
      await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
      if (_initialized) {
        unawaited(_loadInterstitial());
      }
    } catch (_) {
      _initFailed = true;
    }
  }

  static Future<void> _loadInterstitial() async {
    if (!_initialized || _interstitialLoading) return;
    _interstitialLoading = true;
    try {
      final completer = Completer<void>();
      UnityAds.load(
        placementId: AdsConfig.interstitialPlacementId,
        onComplete: (placementId) {
          if (!completer.isCompleted) completer.complete();
        },
        onFailed: (placementId, error, message) {
          if (!completer.isCompleted) completer.complete();
        },
      );
      await completer.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {},
      );
    } catch (_) {
      // Silent: ad na mile to UI par koi asar nahi.
    } finally {
      _interstitialLoading = false;
    }
  }

  /// App-open interstitial: har cold start mein ek dafa, baghair cap.
  /// Home ke first frame ke baad call karen; startup kabhi block
  /// nahi hota, fail ho to silent no-op.
  static void showAppOpenInterstitial() {
    if (_appOpenTried) return;
    _appOpenTried = true;
    if (!AdsConfig.isConfigured || _isTest) return;
    if (!_initialized) {
      // SDK abhi start ho raha hai (init main mein unawaited hai):
      // is launch ka ad khone ki bajaye ek dafa 8s baad retry.
      if (!_appOpenRetried) {
        _appOpenRetried = true;
        Future.delayed(const Duration(seconds: 8), () {
          _appOpenTried = false;
          showAppOpenInterstitial();
        });
      }
      return;
    }
    _showInterstitial();
  }

  /// PDF complete/share/print ke BAAD call karen. Har PDF par
  /// interstitial try hota hai; koi 2-hour cap nahi.
  static void maybeShowPdfInterstitial() {
    if (!AdsConfig.isConfigured || _isTest) return;
    if (!_initialized) {
      unawaited(init().then((_) => _showInterstitial()));
      return;
    }
    _showInterstitial();
  }

  static void _showInterstitial({bool retry = true}) {
    try {
      UnityAds.showVideoAd(
        placementId: AdsConfig.interstitialPlacementId,
        onStart: (placementId) {},
        onClick: (placementId) {},
        onSkipped: (placementId) => unawaited(_loadInterstitial()),
        onComplete: (placementId) => unawaited(_loadInterstitial()),
        onFailed: (placementId, error, message) {
          unawaited(
            _loadInterstitial().then((_) {
              if (retry) {
                Future.delayed(
                  const Duration(seconds: 2),
                  () => _showInterstitial(retry: false),
                );
              }
            }),
          );
        },
      );
    } catch (_) {
      unawaited(_loadInterstitial());
    }
  }
}

/// Unity banner (Home ke neeche). Load hone tak / fail hone par
/// kuch render nahi karta, taake layout mein khali band na rahe.
/// Placeholder IDs par hamesha zero-height hai.
class UnityBannerAdWidget extends StatefulWidget {
  const UnityBannerAdWidget({super.key});

  @override
  State<UnityBannerAdWidget> createState() => _UnityBannerAdWidgetState();
}

class _UnityBannerAdWidgetState extends State<UnityBannerAdWidget> {
  bool _loaded = false;

  @override
  Widget build(BuildContext context) {
    if (!AdsConfig.isConfigured || UnityAdsService._isTest) {
      return const SizedBox.shrink();
    }
    // Ek hi UnityBannerAd mounted rehta hai (maintainState) taake
    // rebuild par reload na ho; Visibility sirf jagah control
    // karti hai jab banner load ho jaye.
    return Visibility(
      visible: _loaded,
      maintainState: true,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 50,
          child: Center(
            child: UnityBannerAd(
              placementId: AdsConfig.bannerPlacementId,
              onLoad: (placementId) {
                if (mounted) setState(() => _loaded = true);
              },
              onClick: (placementId) {},
              onShown: (placementId) {},
              onFailed: (placementId, error, message) {
                if (mounted) setState(() => _loaded = false);
              },
            ),
          ),
        ),
      ),
    );
  }
}
