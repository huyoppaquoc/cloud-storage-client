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
    this.googleClientSecret = '',
    this.endpoint = '',
    this.s3AccountId,
    this.s3AccountName = '',
  });

  static const empty = AppConfig(
    region: '',
    bucket: '',
    accessKey: '',
    secretKey: '',
    sessionToken: '',
    googleClientId: '',
    googleClientSecret: '',
    endpoint: '',
    s3AccountId: null,
    s3AccountName: '',
  );

  final String region;
  final String bucket;
  final String accessKey;
  final String secretKey;
  final String sessionToken;
  final String googleClientId;
  final String googleClientSecret;
  final String endpoint;
  final String? s3AccountId;
  final String s3AccountName;

  bool get s3Ready =>
      region.isNotEmpty &&
      bucket.isNotEmpty &&
      accessKey.isNotEmpty &&
      secretKey.isNotEmpty;
}

class S3Profile {
  const S3Profile({
    required this.id,
    required this.name,
    required this.region,
    required this.bucket,
    required this.accessKey,
    required this.secretKey,
    required this.sessionToken,
    this.endpoint = '',
  });

  final String id;
  final String name;
  final String region;
  final String bucket;
  final String accessKey;
  final String secretKey;
  final String sessionToken;
  final String endpoint;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'region': region,
    'bucket': bucket,
    'accessKey': accessKey,
    'secretKey': secretKey,
    'sessionToken': sessionToken,
    'endpoint': endpoint,
  };

  factory S3Profile.fromJson(Map<String, dynamic> json) => S3Profile(
    id: json['id'] as String,
    name: json['name'] as String,
    region: json['region'] as String,
    bucket: json['bucket'] as String,
    accessKey: json['accessKey'] as String,
    secretKey: json['secretKey'] as String,
    sessionToken: json['sessionToken'] as String? ?? '',
    endpoint: json['endpoint'] as String? ?? '',
  );
}

class StorageSettingsBackup {
  const StorageSettingsBackup({
    required this.s3Profiles,
    required this.activeS3ProfileId,
    required this.googleClientId,
    required this.googleClientSecret,
  });

  static const _version = 1;

  final List<S3Profile> s3Profiles;
  final String? activeS3ProfileId;
  final String googleClientId;
  final String googleClientSecret;

  String toJsonString() => const JsonEncoder.withIndent('  ').convert({
    'version': _version,
    's3Profiles': s3Profiles.map((profile) => profile.toJson()).toList(),
    'activeS3ProfileId': activeS3ProfileId,
    'googleClientId': googleClientId,
    'googleClientSecret': googleClientSecret,
  });

  factory StorageSettingsBackup.fromJsonString(String value) {
    final decoded = jsonDecode(value);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Settings file must contain a JSON object.');
    }
    if (decoded['version'] != _version) {
      throw const FormatException('Unsupported settings file version.');
    }

    final rawProfiles = decoded['s3Profiles'];
    if (rawProfiles is! List) {
      throw const FormatException('Settings file has no S3 profile list.');
    }
    final profiles = <S3Profile>[];
    final profileIds = <String>{};
    for (final rawProfile in rawProfiles) {
      if (rawProfile is! Map) {
        throw const FormatException('S3 profiles must be JSON objects.');
      }
      final profile = rawProfile.cast<String, dynamic>();
      String requiredString(String key) {
        final field = profile[key];
        if (field is! String || field.isEmpty) {
          throw FormatException('S3 profile has an invalid "$key" field.');
        }
        return field;
      }

      final id = requiredString('id');
      if (!profileIds.add(id)) {
        throw const FormatException('Settings file contains duplicate S3 IDs.');
      }
      final sessionToken = profile['sessionToken'];
      final endpoint = profile['endpoint'];
      if ((sessionToken != null && sessionToken is! String) ||
          (endpoint != null && endpoint is! String)) {
        throw const FormatException('S3 profile contains an invalid field.');
      }
      profiles.add(
        S3Profile(
          id: id,
          name: requiredString('name'),
          region: requiredString('region'),
          bucket: requiredString('bucket'),
          accessKey: requiredString('accessKey'),
          secretKey: requiredString('secretKey'),
          sessionToken: sessionToken as String? ?? '',
          endpoint: endpoint as String? ?? '',
        ),
      );
    }

    final activeId = decoded['activeS3ProfileId'];
    if (activeId != null &&
        (activeId is! String || !profileIds.contains(activeId))) {
      throw const FormatException('Settings file has an invalid active S3 ID.');
    }
    final googleClientId = decoded['googleClientId'];
    final googleClientSecret = decoded['googleClientSecret'];
    if (googleClientId is! String || googleClientSecret is! String) {
      throw const FormatException('Settings file has invalid Google settings.');
    }
    return StorageSettingsBackup(
      s3Profiles: List.unmodifiable(profiles),
      activeS3ProfileId: activeId as String?,
      googleClientId: googleClientId,
      googleClientSecret: googleClientSecret,
    );
  }
}

class GoogleSession {
  const GoogleSession({
    required this.accountId,
    required this.email,
    required this.displayName,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.serviceAccountJson,
  });

  final String accountId;
  final String email;
  final String displayName;
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? serviceAccountJson;

  bool get isServiceAccount => serviceAccountJson != null;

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
    'serviceAccountJson': serviceAccountJson,
  };

  factory GoogleSession.fromJson(Map<String, dynamic> json) {
    final accessToken = json['accessToken'] as String?;
    final serviceAccountJson = json['serviceAccountJson'] as String?;
    if ((accessToken == null || accessToken.isEmpty) &&
        (serviceAccountJson == null || serviceAccountJson.isEmpty)) {
      throw const FormatException('Stored Google account has no access token.');
    }
    return GoogleSession(
      accountId: json['accountId'] as String? ?? 'legacy',
      email: json['email'] as String? ?? '',
      displayName: json['displayName'] as String? ?? 'Google Drive account',
      accessToken: accessToken ?? '',
      refreshToken: json['refreshToken'] as String?,
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
      serviceAccountJson: serviceAccountJson,
    );
  }
}

class SecureConfigStore {
  static const _legacyRegionKey = 's3.region';
  static const _legacyBucketKey = 's3.bucket';
  static const _legacyAccessKey = 's3.access_key';
  static const _legacySecretKey = 's3.secret_key';
  static const _legacySessionTokenKey = 's3.session_token';
  static const _s3ProfilesKey = 's3.profiles';
  static const _activeS3ProfileKey = 's3.active_profile';
  static const _googleClientIdKey = 'google.client_id';
  static const _googleClientSecretKey = 'google.client_secret';
  static const _legacyGoogleSessionKey = 'google.session';
  static const _googleAccountsKey = 'google.accounts';
  static const _activeGoogleAccountKey = 'google.active_account';

  static const _storage = FlutterSecureStorage();
  List<S3Profile> _s3Profiles = [];
  String? _activeS3ProfileId;
  List<GoogleSession> _googleAccounts = [];
  String? _activeGoogleAccountId;

  List<S3Profile> get s3ProfilesSync => List.unmodifiable(_s3Profiles);

  String? get activeS3ProfileIdSync {
    final activeId = _activeS3ProfileId;
    if (activeId != null &&
        _s3Profiles.any((profile) => profile.id == activeId)) {
      return activeId;
    }
    return _s3Profiles.firstOrNull?.id;
  }

  S3Profile? get activeS3ProfileSync {
    final activeId = activeS3ProfileIdSync;
    if (activeId == null) return null;
    for (final profile in _s3Profiles) {
      if (profile.id == activeId) return profile;
    }
    return null;
  }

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
    await readS3Profiles();
    final profile = activeS3ProfileSync;
    final googleClientId = await _storage.read(key: _googleClientIdKey);
    final googleClientSecret = await _storage.read(key: _googleClientSecretKey);
    return AppConfig(
      region: profile?.region ?? '',
      bucket: profile?.bucket ?? '',
      accessKey: profile?.accessKey ?? '',
      secretKey: profile?.secretKey ?? '',
      sessionToken: profile?.sessionToken ?? '',
      googleClientId: googleClientId ?? '',
      googleClientSecret: googleClientSecret ?? '',
      endpoint: profile?.endpoint ?? '',
      s3AccountId: profile?.id,
      s3AccountName: profile?.name ?? '',
    );
  }

  Future<String> exportSettings() async {
    await readS3Profiles();
    return StorageSettingsBackup(
      s3Profiles: s3ProfilesSync,
      activeS3ProfileId: activeS3ProfileIdSync,
      googleClientId: await _storage.read(key: _googleClientIdKey) ?? '',
      googleClientSecret:
          await _storage.read(key: _googleClientSecretKey) ?? '',
    ).toJsonString();
  }

  Future<void> importSettings(String value) async {
    final backup = StorageSettingsBackup.fromJsonString(value);
    _s3Profiles = List.of(backup.s3Profiles);
    _activeS3ProfileId = backup.activeS3ProfileId;
    await _storage.write(key: _googleClientIdKey, value: backup.googleClientId);
    await _storage.write(
      key: _googleClientSecretKey,
      value: backup.googleClientSecret,
    );
    await _persistS3Profiles();
  }

  Future<List<S3Profile>> readS3Profiles() async {
    final value = await _storage.read(key: _s3ProfilesKey);
    if (value == null) {
      final legacyRegion = await _storage.read(key: _legacyRegionKey);
      final legacyBucket = await _storage.read(key: _legacyBucketKey);
      final legacyAccessKey = await _storage.read(key: _legacyAccessKey);
      final legacySecretKey = await _storage.read(key: _legacySecretKey);
      final legacySessionToken = await _storage.read(
        key: _legacySessionTokenKey,
      );
      final hasLegacyS3Config = [
        legacyRegion,
        legacyBucket,
        legacyAccessKey,
        legacySecretKey,
      ].any((value) => value != null && value.isNotEmpty);
      if (!hasLegacyS3Config) {
        _s3Profiles = [];
        _activeS3ProfileId = null;
        return s3ProfilesSync;
      }

      final legacyProfile = S3Profile(
        id: 'legacy',
        name: legacyBucket?.isNotEmpty == true ? legacyBucket! : 'S3 account',
        region: legacyRegion ?? '',
        bucket: legacyBucket ?? '',
        accessKey: legacyAccessKey ?? '',
        secretKey: legacySecretKey ?? '',
        sessionToken: legacySessionToken ?? '',
      );
      _s3Profiles = [legacyProfile];
      _activeS3ProfileId = legacyProfile.id;
      await _persistS3Profiles();
      await _storage.delete(key: _legacyRegionKey);
      await _storage.delete(key: _legacyBucketKey);
      await _storage.delete(key: _legacyAccessKey);
      await _storage.delete(key: _legacySecretKey);
      await _storage.delete(key: _legacySessionTokenKey);
      return s3ProfilesSync;
    }

    final json = jsonDecode(value) as List<dynamic>;
    _s3Profiles = json
        .map(
          (profile) =>
              S3Profile.fromJson((profile as Map).cast<String, dynamic>()),
        )
        .toList();
    _activeS3ProfileId = await _storage.read(key: _activeS3ProfileKey);
    if (!_s3Profiles.any((profile) => profile.id == _activeS3ProfileId)) {
      _activeS3ProfileId = _s3Profiles.firstOrNull?.id;
    }
    return s3ProfilesSync;
  }

  Future<AppConfig> writeConfig(AppConfig config) async {
    await readS3Profiles();
    await _storage.write(key: _googleClientIdKey, value: config.googleClientId);
    await _storage.write(
      key: _googleClientSecretKey,
      value: config.googleClientSecret,
    );
    if (!config.s3Ready) return config;

    final profileId =
        config.s3AccountId ?? 's3-${DateTime.now().microsecondsSinceEpoch}';
    final profile = S3Profile(
      id: profileId,
      name: config.s3AccountName.trim().isEmpty
          ? config.bucket
          : config.s3AccountName.trim(),
      region: config.region.trim(),
      bucket: config.bucket.trim(),
      accessKey: config.accessKey.trim(),
      secretKey: config.secretKey,
      sessionToken: config.sessionToken.trim(),
      endpoint: config.endpoint.trim(),
    );
    final existingIndex = _s3Profiles.indexWhere(
      (item) => item.id == profileId,
    );
    if (existingIndex < 0) {
      _s3Profiles.add(profile);
    } else {
      _s3Profiles[existingIndex] = profile;
    }
    _activeS3ProfileId = profile.id;
    await _persistS3Profiles();
    return AppConfig(
      region: profile.region,
      bucket: profile.bucket,
      accessKey: profile.accessKey,
      secretKey: profile.secretKey,
      sessionToken: profile.sessionToken,
      endpoint: profile.endpoint,
      googleClientId: config.googleClientId,
      googleClientSecret: config.googleClientSecret,
      s3AccountId: profile.id,
      s3AccountName: profile.name,
    );
  }

  Future<void> setActiveS3Profile(String profileId) async {
    await readS3Profiles();
    if (!_s3Profiles.any((profile) => profile.id == profileId)) {
      throw ArgumentError.value(profileId, 'profileId', 'Unknown S3 profile');
    }
    _activeS3ProfileId = profileId;
    await _storage.write(key: _activeS3ProfileKey, value: profileId);
  }

  Future<void> _persistS3Profiles() async {
    await _storage.write(
      key: _s3ProfilesKey,
      value: jsonEncode(
        _s3Profiles.map((profile) => profile.toJson()).toList(),
      ),
    );
    final activeId = _activeS3ProfileId;
    if (activeId == null) {
      await _storage.delete(key: _activeS3ProfileKey);
    } else {
      await _storage.write(key: _activeS3ProfileKey, value: activeId);
    }
  }

  Future<void> clearS3Profile(String profileId) async {
    await readS3Profiles();
    _s3Profiles.removeWhere((profile) => profile.id == profileId);
    if (_activeS3ProfileId == profileId) {
      _activeS3ProfileId = _s3Profiles.firstOrNull?.id;
    }
    await _persistS3Profiles();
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
          (account) =>
              GoogleSession.fromJson((account as Map).cast<String, dynamic>()),
        )
        .toList();
    _activeGoogleAccountId = await _storage.read(key: _activeGoogleAccountKey);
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
    final account =
        session.refreshToken == null &&
            existingIndex >= 0 &&
            !session.isServiceAccount
        ? GoogleSession(
            accountId: session.accountId,
            email: session.email,
            displayName: session.displayName,
            accessToken: session.accessToken,
            refreshToken: _googleAccounts[existingIndex].refreshToken,
            expiresAt: session.expiresAt,
            serviceAccountJson: session.serviceAccountJson,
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
      throw ArgumentError.value(
        accountId,
        'accountId',
        'Unknown Google account',
      );
    }
    _activeGoogleAccountId = accountId;
    await _storage.write(key: _activeGoogleAccountKey, value: accountId);
  }

  Future<void> _persistGoogleAccounts() async {
    await _storage.write(
      key: _googleAccountsKey,
      value: jsonEncode(
        _googleAccounts.map((account) => account.toJson()).toList(),
      ),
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
