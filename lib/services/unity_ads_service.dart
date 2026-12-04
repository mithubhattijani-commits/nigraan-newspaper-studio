// Unity Ads service for Nigraan Newspaper Studio (Doner pattern).
//
// - IDs lib/config/ads_config.dart mein hain (real IDs).
//   Jab tak real IDs nahi dalte, ads bilkul band hain — fail-soft:
//   init no-op, banner zero-height, interstitial kabhi nahi.
// - testMode = false (production): real IDs ke baad real ads.
// - Banner: Home ke neeche, load na ho to jagah nahi gherata.
// - Interstitial: app open par (cold start mein ek dafa) aur PDF
//   share ke baad — dono par STRICT cap: max 1 interstitial per
//   2 hours, SharedPreferences mein persisted (restart ke baad bhi).
//   USER COMFORT > REVENUE: shak ho to kam ads dikhao.
// - Har show best-effort hai: fail load/show silent no-op hai,
//   kabhi error dialog nahi, kabhi navigation block nahi.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

  // ---- Interstitial frequency cap (Doner pattern) ----
  // STRICT: max 1 interstitial per 2 hours (app-open + PDF dono
  // triggers isi ek cap ko share karte hain).
  static DateTime? _lastInterstitialAt;
  static const Duration minInterstitialGap = Duration(hours: 2);
  static const String _prefsKeyLastAd =
      'newspaper_unity_last_interstitial_at_ms';

  /// Cap ka pure rule (test ke liye alag rakha hai).
  static bool interstitialCapAllows(DateTime? lastShownAt, DateTime now) {
    if (lastShownAt == null) return true;
    return now.difference(lastShownAt) >= minInterstitialGap;
  }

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
    unawaited(_loadCapState());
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

  static Future<void> _loadCapState() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 5));
      final millis = prefs.getInt(_prefsKeyLastAd);
      if (millis != null && millis > 0) {
        _lastInterstitialAt = DateTime.fromMillisecondsSinceEpoch(millis);
      }
    } catch (_) {
      // Prefs na milein to cap memory mein hi rahega.
    }
  }

  static Future<void> _saveCapState() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 5));
      final last = _lastInterstitialAt;
      if (last != null) {
        await prefs.setInt(_prefsKeyLastAd, last.millisecondsSinceEpoch);
      }
    } catch (_) {
      // Silent: cap persistence best-effort hai.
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

  /// App-open interstitial: cold start mein ek dafa, cap ke andar.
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
    _maybeShowInterstitial();
  }

  /// PDF share ho jane ke BAAD call karen (kaam pehle, ad baad
  /// mein). Cap ke andar ho tabhi dikhega; fail silent hai.
  static void maybeShowPdfInterstitial() {
    if (!AdsConfig.isConfigured || _isTest || !_initialized) return;
    _maybeShowInterstitial();
  }

  static void _maybeShowInterstitial() {
    if (!interstitialCapAllows(_lastInterstitialAt, DateTime.now())) {
      return;
    }
    try {
      UnityAds.showVideoAd(
        placementId: AdsConfig.interstitialPlacementId,
        onStart: (placementId) {
          _lastInterstitialAt = DateTime.now();
          unawaited(_saveCapState());
        },
        onClick: (placementId) {},
        onSkipped: (placementId) => unawaited(_loadInterstitial()),
        onComplete: (placementId) => unawaited(_loadInterstitial()),
        onFailed: (placementId, error, message) =>
            unawaited(_loadInterstitial()),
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
