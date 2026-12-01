import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AppConfig {
  const AppConfig({
    required this.region,
    required this.bucket,
    required this.accessKey,
    required this.secretKey,
    required this.sessionToken,
    required this.googleClientId,
  });

  static const empty = AppConfig(
    region: '',
    bucket: '',
    accessKey: '',
    secretKey: '',
    sessionToken: '',
    googleClientId: '',
  );

  final String region;
  final String bucket;
  final String accessKey;
  final String secretKey;
  final String sessionToken;
  final String googleClientId;

  bool get s3Ready =>
      region.isNotEmpty &&
      bucket.isNotEmpty &&
      accessKey.isNotEmpty &&
      secretKey.isNotEmpty;
}

class GoogleSession {
  const GoogleSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
}

class SecureConfigStore {
  static const _regionKey = 's3.region';
  static const _bucketKey = 's3.bucket';
  static const _accessKey = 's3.access_key';
  static const _secretKey = 's3.secret_key';
  static const _sessionTokenKey = 's3.session_token';
  static const _googleClientIdKey = 'google.client_id';
  static const _googleSessionKey = 'google.session';

  static const _storage = FlutterSecureStorage();
  bool _hasGoogleSession = false;

  bool get hasGoogleSessionSync => _hasGoogleSession;

  Future<AppConfig> readConfig() async {
    final region = await _storage.read(key: _regionKey);
    final bucket = await _storage.read(key: _bucketKey);
    final accessKey = await _storage.read(key: _accessKey);
    final secretKey = await _storage.read(key: _secretKey);
    final sessionToken = await _storage.read(key: _sessionTokenKey);
    final googleClientId = await _storage.read(key: _googleClientIdKey);
    return AppConfig(
      region: region ?? '',
      bucket: bucket ?? '',
      accessKey: accessKey ?? '',
      secretKey: secretKey ?? '',
      sessionToken: sessionToken ?? '',
      googleClientId: googleClientId ?? '',
    );
  }

  Future<void> writeConfig(AppConfig config) async {
    await _storage.write(key: _regionKey, value: config.region);
    await _storage.write(key: _bucketKey, value: config.bucket);
    await _storage.write(key: _accessKey, value: config.accessKey);
    await _storage.write(key: _secretKey, value: config.secretKey);
    await _storage.write(key: _sessionTokenKey, value: config.sessionToken);
    await _storage.write(key: _googleClientIdKey, value: config.googleClientId);
  }

  Future<bool> hasGoogleSession() async {
    _hasGoogleSession = await readGoogleSession() != null;
    return _hasGoogleSession;
  }

  Future<GoogleSession?> readGoogleSession() async {
    final value = await _storage.read(key: _googleSessionKey);
    if (value == null) {
      _hasGoogleSession = false;
      return null;
    }
    final json = jsonDecode(value) as Map<String, dynamic>;
    final accessToken = json['accessToken'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      _hasGoogleSession = false;
      return null;
    }
    _hasGoogleSession = true;
    return GoogleSession(
      accessToken: accessToken,
      refreshToken: json['refreshToken'] as String?,
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
    );
  }

  Future<void> writeGoogleSession(GoogleSession session) async {
    await _storage.write(
      key: _googleSessionKey,
      value: jsonEncode({
        'accessToken': session.accessToken,
        'refreshToken': session.refreshToken,
        'expiresAt': session.expiresAt?.toUtc().toIso8601String(),
      }),
    );
    _hasGoogleSession = true;
  }

  Future<void> clearGoogleSession() async {
    await _storage.delete(key: _googleSessionKey);
    _hasGoogleSession = false;
  }
}
