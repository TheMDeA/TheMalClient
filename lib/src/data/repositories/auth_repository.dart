import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:malclient/src/core/api/mal_api_client.dart';
import 'package:malclient/src/core/config.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// MAL OAuth2 (PKCE) + token storage.
///
/// The full login flow:
///   1. [beginLogin] builds the authorize URL (generating + storing the
///      PKCE verifier) — the app opens it in the browser.
///   2. MAL redirects to `malclient://oauth?code=...` (intent-filter in
///      AndroidManifest.xml); the app captures it via app_links.
///   3. [exchangeCode] trades the code for access/refresh tokens.
///   4. [getValidAccessToken] / [refresh] keep the token usable.
class AuthRepository {
  final FlutterSecureStorage _storage;
  final SharedPreferences _prefs;
  final Dio _tokenDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  Future<TokenRefreshResult>? _refreshFuture;
  String? _cachedAccessToken;
  DateTime? _cachedExpiry;

  static const _kAccess = 'mal_access_token';
  static const _kRefresh = 'mal_refresh_token';
  static const _kExpiry = 'mal_token_expiry_ms';
  static const _kVerifier = 'mal_code_verifier';
  static const _kState = 'mal_oauth_state';
  static const _kDemo = 'demo_mode';

  AuthRepository(this._storage, this._prefs);

  // ---------- demo mode ----------

  Future<bool> isDemoMode() async => _prefs.getBool(_kDemo) ?? false;

  Future<void> setDemoMode(bool value) => _prefs.setBool(_kDemo, value);

  // ---------- tokens ----------

  Future<String?> getAccessToken() async {
    if (_cachedAccessToken != null) return _cachedAccessToken;
    _cachedAccessToken = await _storage.read(key: _kAccess);
    return _cachedAccessToken;
  }

  Future<DateTime?> _expiry() async {
    if (_cachedExpiry != null) return _cachedExpiry;
    final ms = await _storage.read(key: _kExpiry);
    if (ms == null) return null;
    _cachedExpiry = DateTime.fromMillisecondsSinceEpoch(int.tryParse(ms) ?? 0);
    return _cachedExpiry;
  }

  /// Returns a usable access token, refreshing first if it is expired.
  /// Returns null when the user is not logged in or the refresh token was
  /// definitively rejected by MAL (in which case [onAuthExpired] is invoked).
  Future<String?> getValidAccessToken({void Function()? onAuthExpired}) async {
    final token = await getAccessToken();
    if (token == null) return null;
    final expiry = await _expiry();
    if (expiry != null &&
        DateTime.now().isAfter(expiry.subtract(const Duration(minutes: 2)))) {
      final result = await refresh();
      switch (result) {
        case TokenRefreshResult.refreshed:
          return getAccessToken();
        case TokenRefreshResult.authRejected:
          onAuthExpired?.call();
          return null;
        case TokenRefreshResult.transientError:
          // Keep the existing token so offline/transient failures don't fall
          // back to X-MAL-CLIENT-ID or wipe the user's session.
          return token;
      }
    }
    return token;
  }

  Future<bool> hasTokens() async => await getAccessToken() != null;

  Future<void> _saveTokens(Map<String, dynamic> json) async {
    final access = json['access_token'] as String?;
    final refresh = json['refresh_token'] as String?;
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 0;
    if (access == null) throw const FormatException('No access_token');
    final expiry = DateTime.now().add(Duration(seconds: expiresIn));
    await _storage.write(key: _kAccess, value: access);
    if (refresh != null) await _storage.write(key: _kRefresh, value: refresh);
    await _storage.write(
      key: _kExpiry,
      value: expiry.millisecondsSinceEpoch.toString(),
    );
    _cachedAccessToken = access;
    _cachedExpiry = expiry;
  }

  /// POSTs to MAL's token endpoint with the given client-auth scheme.
  ///
  /// - [useBasic] = false: MAL Scheme 2 — `client_secret` in the body
  ///   (DailyAL-style).
  /// - [useBasic] = true: MAL Scheme 1 — HTTP Basic with
  ///   `client_id:client_secret` (no secret in the body, per the docs'
  ///   Scheme 1 example).
  Future<Response<Map<String, dynamic>>> _postToken(
      Map<String, String> data, bool useBasic) {
    final body = Map<String, String>.from(data);
    Map<String, String>? headers;
    if (useBasic) {
      body.remove('client_secret');
      headers = {
        'Authorization':
            'Basic ${base64.encode(utf8.encode('$malClientId:$malClientSecret'))}',
      };
    }
    return _tokenDio.post<Map<String, dynamic>>(
      malTokenUrl,
      data: body,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: headers,
      ),
    );
  }

  static bool _isClientAuthFailed(DioException e) {
    final data = e.response?.data;
    if (data is! Map) return false;
    if (data['error'] == 'invalid_client') return true;
    final detail =
        '${data['error_description'] ?? ''} ${data['message'] ?? ''}';
    return detail.toLowerCase().contains('client authentication failed');
  }

  /// Tries to refresh the access token. Concurrent callers share a single
  /// in-flight request so MAL's refresh-token rotation never collides.
  Future<TokenRefreshResult> refresh() {
    final inFlight = _refreshFuture;
    if (inFlight != null) return inFlight;
    final future = _performRefresh();
    _refreshFuture = future;
    return future.whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
      }
    });
  }

  Future<TokenRefreshResult> _performRefresh() async {
    final refreshToken = await _storage.read(key: _kRefresh);
    if (refreshToken == null || refreshToken.isEmpty) {
      return TokenRefreshResult.authRejected;
    }
    for (final useBasic in [false, true]) {
      try {
        final res = await _postToken({
          'grant_type': 'refresh_token',
          'client_id': malClientId,
          'client_secret': malClientSecret,
          'refresh_token': refreshToken,
        }, useBasic);
        await _saveTokens(res.data as Map<String, dynamic>);
        return TokenRefreshResult.refreshed;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        final authFailed = code == 401 && _isClientAuthFailed(e);
        if (authFailed && !useBasic) continue; // retry with Scheme 1
        if (code == 400 || code == 401) {
          return TokenRefreshResult.authRejected;
        }
        return TokenRefreshResult.transientError;
      } catch (_) {
        return TokenRefreshResult.transientError;
      }
    }
    return TokenRefreshResult.authRejected;
  }

  // ---------- PKCE login ----------

  String _makeRandomToken(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final rnd = Random.secure();
    return List.generate(length, (_) => chars[rnd.nextInt(chars.length)])
        .join();
  }

  String _challengeFor(String verifier) {
    // MAL only supports the `plain` PKCE method: the challenge is the
    // verifier itself, no hashing.
    return verifier;
  }

  /// Builds the MAL authorize URL and stores the PKCE verifier and OAuth2
  /// state nonce for the later token exchange.
  Future<Uri> beginLogin() async {
    final verifier = _makeRandomToken(96);
    final state = _makeRandomToken(32);
    await _storage.write(key: _kVerifier, value: verifier);
    await _storage.write(key: _kState, value: state);
    return Uri.parse(malAuthorizeUrl).replace(queryParameters: {
      'response_type': 'code',
      'client_id': malClientId,
      'redirect_uri': malRedirectUri,
      'code_challenge': _challengeFor(verifier),
      'code_challenge_method': 'plain',
      'state': state,
    });
  }

  /// Exchanges the `code` from the `malclient://oauth` redirect for tokens.
  ///
  /// MAL compares `redirect_uri` strictly — a missing or extra trailing slash
  /// vs. the value the authorization server recorded yields `invalid_grant`
  /// (MAL redirects to `malclient://oauth/`, with slash). So on
  /// `invalid_grant` we retry once with the alternate trailing-slash form
  /// before surfacing the error.
  ///
  /// Client authentication is tried as MAL Scheme 2 first (`client_secret`
  /// in the body); if MAL answers 401 "Client authentication failed" we
  /// retry once as Scheme 1 (HTTP Basic with the secret).
  Future<void> exchangeCode(String code, {String? state}) async {
    final expectedState = await _storage.read(key: _kState);
    if (expectedState == null || expectedState != state) {
      throw StateError('OAuth state mismatch; please restart login.');
    }
    final verifier = await _storage.read(key: _kVerifier);
    if (verifier == null) {
      throw StateError('No PKCE verifier stored; restart login.');
    }
    for (final useBasic in [false, true]) {
      try {
        await _exchangeWithScheme(code, verifier, useBasic);
        return;
      } on DioException catch (e) {
        final authFailed =
            e.response?.statusCode == 401 && _isClientAuthFailed(e);
        if (authFailed && !useBasic) continue; // retry with Scheme 1
        rethrow;
      }
    }
  }

  /// Single-scheme token exchange with the trailing-slash `redirect_uri`
  /// retry and transient connection retries.
  Future<void> _exchangeWithScheme(
      String code, String verifier, bool useBasic) async {
    Map<String, String> tokenData(String redirectUri) => {
          'grant_type': 'authorization_code',
          'client_id': malClientId,
          'client_secret': malClientSecret,
          'code': code,
          'code_verifier': verifier,
          'redirect_uri': redirectUri,
        };

    final redirectForms = <String>{
      malRedirectUri,
      malRedirectUri.endsWith('/')
          ? malRedirectUri.substring(0, malRedirectUri.length - 1)
          : '$malRedirectUri/',
    }.toList();

    // The network can hiccup right as the browser hands control back;
    // retry transient connection failures before giving up.
    const attempts = 3;
    DioException? lastError;
    for (var r = 0; r < redirectForms.length; r++) {
      for (var i = 1;; i++) {
        try {
          final res =
              await _postToken(tokenData(redirectForms[r]), useBasic);
          await _saveTokens(res.data as Map<String, dynamic>);
          await _storage.delete(key: _kVerifier);
          await _storage.delete(key: _kState);
          await setDemoMode(false);
          return;
        } on DioException catch (e) {
          if (e.type == DioExceptionType.connectionError && i < attempts) {
            await Future.delayed(Duration(seconds: i));
            continue;
          }
          if (e.response?.statusCode == 400 &&
              r == 0 &&
              _isInvalidGrant(e)) {
            // Possibly a redirect_uri strictness mismatch: retry once with
            // the alternate trailing-slash form.
            lastError = e;
            break;
          }
          rethrow;
        }
      }
    }
    throw lastError!;
  }

  static bool _isInvalidGrant(DioException e) {
    final data = e.response?.data;
    return data is Map && data['error'] == 'invalid_grant';
  }

  /// Human-readable explanation for auth failures (shown on the login page).
  static String friendlyError(Object? e) {
    if (e is DioException) {
      final detail = '${e.message ?? ''} ${e.error ?? ''}';
      if (e.type == DioExceptionType.connectionError ||
          detail.contains('Failed host lookup')) {
        return "Couldn't reach myanimelist.net. Check your connection — "
            'some networks block MyAnimeList: try mobile data instead of '
            'Wi-Fi (or vice versa), a VPN, or set Private DNS to "dns.google" '
            'in Android settings.';
      }
      if (e.response?.statusCode == 401) {
        // 401 is unexpected here. Either the token endpoint rejected client
        // authentication (e.g. the MAL app was registered as a confidential
        // client and the request lacks its client_secret) or the API rejected
        // the access token. Surface where it happened + MAL's own reason.
        final data = e.response?.data;
        final serverDetail = data is Map
            ? (data['error_description'] ??
                    data['message'] ??
                    data['error'] ??
                    '')
                .toString()
            : data.toString();
        final uri = e.requestOptions.uri;
        final where = '${uri.host}${uri.path}';
        final hint =
            serverDetail.isNotEmpty ? ' (reason: $serverDetail)' : '';
        return 'MyAnimeList refused the request (401) at $where$hint.';
      }
      if (e.response?.statusCode == 400) {
        // Surface MAL's own reason (e.g. invalid_grant) instead of a generic
        // message — it pinpoints whether the code was reused, expired, or
        // mismatched.
        final data = e.response?.data;
        final serverDetail = data is Map
            ? (data['error_description'] ?? data['message'] ?? data['error'] ?? '')
                .toString()
            : data.toString();
        final hint =
            serverDetail.isNotEmpty ? ' (reason: $serverDetail)' : '';
        return 'MyAnimeList rejected the login request$hint. Please force-close '
            'the app and log in again from the start.';
      }
    }
    return e.toString();
  }

  Future<void> logout() async {
    _cachedAccessToken = null;
    _cachedExpiry = null;
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
    await _storage.delete(key: _kExpiry);
    await _storage.delete(key: _kVerifier);
    await _storage.delete(key: _kState);
    await setDemoMode(false);
  }
}
