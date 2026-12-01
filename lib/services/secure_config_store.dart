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
    required this.accountId,
    required this.email,
    required this.displayName,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accountId;
  final String email;
  final String displayName;
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  String get label => displayName.isNotEmpty
      ? displayName
      : email.isNotEmpty
      ? email
      : 'Google Drive account';

  Map<String, Object?> toJson() => {
    'accountId': accountId,
    'email': email,
    'displayName': displayName,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
  };

  factory GoogleSession.fromJson(Map<String, dynamic> json) {
    final accessToken = json['accessToken'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw const FormatException('Stored Google account has no access token.');
    }
    return GoogleSession(
      accountId: json['accountId'] as String? ?? 'legacy',
      email: json['email'] as String? ?? '',
      displayName: json['displayName'] as String? ?? 'Google Drive account',
      accessToken: accessToken,
      refreshToken: json['refreshToken'] as String?,
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
    );
  }
}

class SecureConfigStore {
  static const _regionKey = 's3.region';
  static const _bucketKey = 's3.bucket';
  static const _accessKey = 's3.access_key';
  static const _secretKey = 's3.secret_key';
  static const _sessionTokenKey = 's3.session_token';
  static const _googleClientIdKey = 'google.client_id';
  static const _legacyGoogleSessionKey = 'google.session';
  static const _googleAccountsKey = 'google.accounts';
  static const _activeGoogleAccountKey = 'google.active_account';

  static const _storage = FlutterSecureStorage();
  List<GoogleSession> _googleAccounts = [];
  String? _activeGoogleAccountId;

  bool get hasGoogleSessionSync => activeGoogleAccountSync != null;

  List<GoogleSession> get googleAccountsSync =>
      List.unmodifiable(_googleAccounts);

  String? get activeGoogleAccountIdSync {
    final activeId = _activeGoogleAccountId;
    if (activeId != null &&
        _googleAccounts.any((account) => account.accountId == activeId)) {
      return activeId;
    }
    return _googleAccounts.firstOrNull?.accountId;
  }

  GoogleSession? get activeGoogleAccountSync {
    final activeId = activeGoogleAccountIdSync;
    if (activeId == null) return null;
    for (final account in _googleAccounts) {
      if (account.accountId == activeId) return account;
    }
    return null;
  }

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
    return await readGoogleSession() != null;
  }

  Future<List<GoogleSession>> readGoogleAccounts() async {
    final value = await _storage.read(key: _googleAccountsKey);
    if (value == null) {
      final legacyValue = await _storage.read(key: _legacyGoogleSessionKey);
      if (legacyValue == null) {
        _googleAccounts = [];
        _activeGoogleAccountId = null;
        return googleAccountsSync;
      }

      final legacyJson = jsonDecode(legacyValue) as Map<String, dynamic>;
      final legacyAccount = GoogleSession.fromJson({
        ...legacyJson,
        'accountId': 'legacy',
        'displayName': 'Google Drive account',
      });
      _googleAccounts = [legacyAccount];
      _activeGoogleAccountId = legacyAccount.accountId;
      await _persistGoogleAccounts();
      await _storage.delete(key: _legacyGoogleSessionKey);
      return googleAccountsSync;
    }

    final json = jsonDecode(value) as List<dynamic>;
    _googleAccounts = json
        .map(
          (account) => GoogleSession.fromJson(
            (account as Map).cast<String, dynamic>(),
          ),
        )
        .toList();
    _activeGoogleAccountId = await _storage.read(
      key: _activeGoogleAccountKey,
    );
    if (!_googleAccounts.any(
      (account) => account.accountId == _activeGoogleAccountId,
    )) {
      _activeGoogleAccountId = _googleAccounts.firstOrNull?.accountId;
    }
    return googleAccountsSync;
  }

  Future<GoogleSession?> readGoogleSession([String? accountId]) async {
    final accounts = await readGoogleAccounts();
    final selectedId = accountId ?? activeGoogleAccountIdSync;
    for (final account in accounts) {
      if (account.accountId == selectedId) return account;
    }
    return null;
  }

  Future<void> writeGoogleSession(GoogleSession session) async {
    await readGoogleAccounts();
    final existingIndex = _googleAccounts.indexWhere(
      (account) => account.accountId == session.accountId,
    );
    final account = session.refreshToken == null && existingIndex >= 0
        ? GoogleSession(
            accountId: session.accountId,
            email: session.email,
            displayName: session.displayName,
            accessToken: session.accessToken,
            refreshToken: _googleAccounts[existingIndex].refreshToken,
            expiresAt: session.expiresAt,
          )
        : session;
    if (existingIndex < 0) {
      _googleAccounts.add(account);
    } else {
      _googleAccounts[existingIndex] = account;
    }
    _activeGoogleAccountId = account.accountId;
    await _persistGoogleAccounts();
  }

  Future<void> setActiveGoogleAccount(String accountId) async {
    await readGoogleAccounts();
    if (!_googleAccounts.any((account) => account.accountId == accountId)) {
      throw ArgumentError.value(accountId, 'accountId', 'Unknown Google account');
    }
    _activeGoogleAccountId = accountId;
    await _storage.write(key: _activeGoogleAccountKey, value: accountId);
  }

  Future<void> _persistGoogleAccounts() async {
    await _storage.write(
      key: _googleAccountsKey,
      value: jsonEncode(_googleAccounts.map((account) => account.toJson()).toList()),
    );
    final activeId = _activeGoogleAccountId;
    if (activeId == null) {
      await _storage.delete(key: _activeGoogleAccountKey);
    } else {
      await _storage.write(key: _activeGoogleAccountKey, value: activeId);
    }
  }

  Future<void> clearGoogleSession([String? accountId]) async {
    await readGoogleAccounts();
    final selectedId = accountId ?? activeGoogleAccountIdSync;
    if (selectedId == null) return;
    _googleAccounts.removeWhere((account) => account.accountId == selectedId);
    if (_activeGoogleAccountId == selectedId) {
      _activeGoogleAccountId = _googleAccounts.firstOrNull?.accountId;
    }
    await _persistGoogleAccounts();
  }

  Future<void> clearAllGoogleSessions() async {
    _googleAccounts = [];
    _activeGoogleAccountId = null;
    await _persistGoogleAccounts();
    await _storage.delete(key: _legacyGoogleSessionKey);
  }
}
