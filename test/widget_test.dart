import 'dart:io';

import 'package:cloud_storage_client/main.dart';
import 'package:cloud_storage_client/models/cloud_file.dart';
import 'package:cloud_storage_client/services/google_drive_service.dart';
import 'package:cloud_storage_client/services/secure_config_store.dart';
import 'package:cloud_storage_client/services/s3_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _MemoryConfigStore extends SecureConfigStore {
  _MemoryConfigStore({
    List<GoogleSession> accounts = const [],
    List<S3Profile> s3Profiles = const [],
  }) : accounts = List.of(accounts),
       s3Profiles = List.of(s3Profiles),
       activeS3Id = s3Profiles.firstOrNull?.id,
       activeId = accounts.firstOrNull?.accountId;

  final List<GoogleSession> accounts;
  final List<S3Profile> s3Profiles;
  String? activeS3Id;
  String? activeId;

  @override
  Future<AppConfig> readConfig() async {
    for (final profile in s3Profiles) {
      if (profile.id == activeS3Id) {
        return AppConfig(
          region: profile.region,
          bucket: profile.bucket,
          accessKey: profile.accessKey,
          secretKey: profile.secretKey,
          sessionToken: profile.sessionToken,
          googleClientId: '',
          googleClientSecret: '',
          s3AccountId: profile.id,
          s3AccountName: profile.name,
        );
      }
    }
    return AppConfig.empty;
  }

  @override
  Future<List<S3Profile>> readS3Profiles() async => s3Profiles;

  @override
  List<S3Profile> get s3ProfilesSync => List.unmodifiable(s3Profiles);

  @override
  String? get activeS3ProfileIdSync => activeS3Id;

  @override
  S3Profile? get activeS3ProfileSync {
    for (final profile in s3Profiles) {
      if (profile.id == activeS3Id) return profile;
    }
    return null;
  }

  @override
  Future<void> setActiveS3Profile(String profileId) async {
    activeS3Id = profileId;
  }

  @override
  Future<void> clearS3Profile(String profileId) async {
    s3Profiles.removeWhere((profile) => profile.id == profileId);
    if (activeS3Id == profileId) {
      activeS3Id = s3Profiles.firstOrNull?.id;
    }
  }

  @override
  Future<bool> hasGoogleSession() async => activeGoogleAccountSync != null;

  @override
  Future<GoogleSession?> readGoogleSession([String? accountId]) async =>
      activeGoogleAccountSync;

  @override
  Future<List<GoogleSession>> readGoogleAccounts() async => accounts;

  @override
  List<GoogleSession> get googleAccountsSync => List.unmodifiable(accounts);

  @override
  String? get activeGoogleAccountIdSync => activeId;

  @override
  GoogleSession? get activeGoogleAccountSync {
    for (final account in accounts) {
      if (account.accountId == activeId) return account;
    }
    return null;
  }

  @override
  Future<void> setActiveGoogleAccount(String accountId) async {
    activeId = accountId;
  }

  @override
  Future<void> clearGoogleSession([String? accountId]) async {
    final selectedId = accountId ?? activeId;
    accounts.removeWhere((account) => account.accountId == selectedId);
    if (activeId == selectedId) {
      activeId = accounts.firstOrNull?.accountId;
    }
  }
}

class _MemoryGoogleDriveService extends GoogleDriveService {
  _MemoryGoogleDriveService(
    super.store, {
    this.files = const [],
    this.listError,
  });

  final List<CloudFile> files;
  final Object? listError;

  @override
  Future<List<CloudFile>> list(String folderId, {String? resourceKey}) async {
    if (listError != null) throw listError!;
    return files;
  }

  @override
  void close() {}
}

class _MemoryS3Service extends S3Service {
  _MemoryS3Service(super.config);

  @override
  Future<List<CloudFile>> list(String prefix) async => const [];
}

GoogleSession _account(String email, String name) => GoogleSession(
  accountId: email.toLowerCase(),
  email: email,
  displayName: name,
  accessToken: 'token-$email',
  refreshToken: 'refresh-$email',
  expiresAt: DateTime.utc(2030),
);

S3Profile _s3Profile(String id, String name) => S3Profile(
  id: id,
  name: name,
  region: 'us-east-1',
  bucket: '$id-bucket',
  accessKey: '$id-access',
  secretKey: '$id-secret',
  sessionToken: '',
);

Future<void> _pumpHome(
  WidgetTester tester, {
  required _MemoryConfigStore store,
  GoogleDriveService? drive,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: StorageHomePage(
        store: store,
        drive: drive ?? _MemoryGoogleDriveService(store),
        s3ServiceBuilder: _MemoryS3Service.new,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('resolves a Drive folder shortcut to its target folder', () {
    final shortcut = CloudFile.fromGoogleDriveJson({
      'id': 'shortcut-id',
      'name': 'Shared folder',
      'mimeType': 'application/vnd.google-apps.shortcut',
      'shortcutDetails': {
        'targetId': 'target-folder-id',
        'targetMimeType': 'application/vnd.google-apps.folder',
        'targetResourceKey': 'folder-resource-key',
      },
    });

    expect(shortcut.id, 'target-folder-id');
    expect(shortcut.name, 'Shared folder');
    expect(shortcut.isFolder, isTrue);
    expect(shortcut.isShortcut, isTrue);
    expect(shortcut.resourceKey, 'folder-resource-key');
  });

  test('resolves a Drive file shortcut to its target file', () {
    final shortcut = CloudFile.fromGoogleDriveJson({
      'id': 'shortcut-id',
      'name': 'Project brief',
      'mimeType': 'application/vnd.google-apps.shortcut',
      'shortcutDetails': {
        'targetId': 'target-file-id',
        'targetMimeType': 'application/vnd.google-apps.document',
        'targetResourceKey': 'file-resource-key',
      },
    });

    expect(shortcut.id, 'target-file-id');
    expect(shortcut.isFolder, isFalse);
    expect(shortcut.isShortcut, isTrue);
    expect(shortcut.mimeType, 'application/vnd.google-apps.document');
    expect(shortcut.downloadName, 'Project brief.pdf');
    expect(shortcut.resourceKey, 'file-resource-key');
  });

  test('loads legacy S3 profiles without a custom endpoint', () {
    final profile = S3Profile.fromJson({
      'id': 'legacy',
      'name': 'Legacy bucket',
      'region': 'us-east-1',
      'bucket': 'legacy-bucket',
      'accessKey': 'access',
      'secretKey': 'secret',
    });

    expect(profile.endpoint, isEmpty);
    expect(
      S3Profile(
        id: 'custom',
        name: 'Custom storage',
        region: 'us-east-1',
        bucket: 'custom-bucket',
        accessKey: 'access',
        secretKey: 'secret',
        sessionToken: '',
        endpoint: 'https://storage.example.com',
      ).toJson()['endpoint'],
      'https://storage.example.com',
    );
  });

  test('settings backups round-trip storage settings', () {
    final backup = StorageSettingsBackup(
      s3Profiles: [
        S3Profile(
          id: 'production',
          name: 'Production',
          region: 'us-east-1',
          bucket: 'production-bucket',
          accessKey: 'access-key',
          secretKey: 'secret-key',
          sessionToken: 'session-token',
          endpoint: 'https://storage.example.com',
        ),
        _s3Profile('development', 'Development'),
      ],
      activeS3ProfileId: 'development',
      googleClientId: 'client-id',
      googleClientSecret: 'client-secret',
    );

    final restored = StorageSettingsBackup.fromJsonString(
      backup.toJsonString(),
    );

    expect(restored.s3Profiles, hasLength(2));
    expect(restored.s3Profiles.first.endpoint, 'https://storage.example.com');
    expect(restored.s3Profiles.first.sessionToken, 'session-token');
    expect(restored.activeS3ProfileId, 'development');
    expect(restored.googleClientId, 'client-id');
    expect(restored.googleClientSecret, 'client-secret');
  });

  test('settings backups reject unsupported versions and duplicate IDs', () {
    expect(
      () => StorageSettingsBackup.fromJsonString('{"version":2}'),
      throwsFormatException,
    );
    expect(
      () => StorageSettingsBackup.fromJsonString('''
        {
          "version": 1,
          "s3Profiles": [
            {"id":"same","name":"One","region":"r","bucket":"b","accessKey":"a","secretKey":"s"},
            {"id":"same","name":"Two","region":"r","bucket":"b","accessKey":"a","secretKey":"s"}
          ],
          "activeS3ProfileId": "same",
          "googleClientId": "",
          "googleClientSecret": ""
        }
      '''),
      throwsFormatException,
    );
  });

  test('restores a service account without an OAuth access token', () {
    const serviceAccountJson = '{"type":"service_account"}';
    final session = GoogleSession.fromJson({
      'accountId': 'reader@example.iam.gserviceaccount.com',
      'email': 'reader@example.iam.gserviceaccount.com',
      'displayName': 'Drive reader',
      'serviceAccountJson': serviceAccountJson,
    });

    expect(session.isServiceAccount, isTrue);
    expect(session.accessToken, isEmpty);
    expect(
      GoogleSession.fromJson(session.toJson()).serviceAccountJson,
      serviceAccountJson,
    );
  });

  test('service account sessions cannot upload files', () async {
    final store = _MemoryConfigStore(
      accounts: [
        GoogleSession(
          accountId: 'reader@example.iam.gserviceaccount.com',
          email: 'reader@example.iam.gserviceaccount.com',
          displayName: 'Drive reader',
          accessToken: '',
          refreshToken: null,
          expiresAt: null,
          serviceAccountJson: '{"type":"service_account"}',
        ),
      ],
    );
    final drive = GoogleDriveService(store);

    await expectLater(
      drive.upload(File('unused.txt'), 'root'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Google service accounts have read-only access in CloudShelf.',
        ),
      ),
    );
    drive.close();
  });

  test('service account keys only use Google’s OAuth token endpoint', () async {
    final drive = GoogleDriveService(_MemoryConfigStore());

    await expectLater(
      drive.connectServiceAccount(
        '{"type":"service_account","token_uri":"https://example.com/token"}',
      ),
      throwsA(isA<FormatException>()),
    );
    drive.close();
  });

  test('expired Google refresh tokens require reauthentication', () async {
    final store = _MemoryConfigStore(
      accounts: [
        GoogleSession(
          accountId: 'reader@example.com',
          email: 'reader@example.com',
          displayName: 'Reader',
          accessToken: 'expired-token',
          refreshToken: 'revoked-refresh-token',
          expiresAt: DateTime.utc(2000),
        ),
      ],
    );
    final drive = GoogleDriveService(
      store,
      client: MockClient((request) async {
        expect(request.url.path, '/token');
        return http.Response(
          '{"error":"invalid_grant",'
          '"error_description":"Token has been expired or revoked."}',
          400,
        );
      }),
    );
    addTearDown(drive.close);

    await expectLater(
      drive.list('root'),
      throwsA(isA<GoogleReauthenticationRequired>()),
    );
  });

  testWidgets('service accounts have read-only Google Drive access', (
    tester,
  ) async {
    final store = _MemoryConfigStore(
      accounts: [
        GoogleSession(
          accountId: 'reader@example.iam.gserviceaccount.com',
          email: 'reader@example.iam.gserviceaccount.com',
          displayName: 'Drive reader',
          accessToken: '',
          refreshToken: null,
          expiresAt: null,
          serviceAccountJson: '{"type":"service_account"}',
        ),
      ],
    );
    await _pumpHome(tester, store: store);

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.text('Read-only access'), findsOneWidget);
    expect(find.text('Upload file'), findsNothing);
  });

  testWidgets('asks before proxying a file with unknown size', (tester) async {
    final store = _MemoryConfigStore(
      accounts: [_account('reader@example.com', 'Reader')],
    );
    await _pumpHome(
      tester,
      store: store,
      drive: _MemoryGoogleDriveService(
        store,
        files: const [
          CloudFile(id: 'unknown-file', name: 'Unknown size', isFolder: false),
        ],
      ),
    );

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Serve Unknown size over HTTP'));
    await tester.pumpAndSettle();

    expect(find.text('File size is unknown'), findsOneWidget);
    expect(
      find.textContaining('entire "Unknown size" file into memory'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('File proxy is running'), findsNothing);
  });

  testWidgets('selects multiple MP4 files for a playlist', (tester) async {
    final store = _MemoryConfigStore(
      accounts: [_account('reader@example.com', 'Reader')],
      s3Profiles: [_s3Profile('test', 'Test')],
    );
    await _pumpHome(
      tester,
      store: store,
      drive: _MemoryGoogleDriveService(
        store,
        files: const [
          CloudFile(
            id: 'movie',
            name: 'Movie.mp4',
            isFolder: false,
            size: 4,
            mimeType: 'video/mp4',
          ),
          CloudFile(
            id: 'song',
            name: 'Song.mp3',
            isFolder: false,
            size: 4,
            mimeType: 'audio/mpeg',
          ),
          CloudFile(
            id: 'second-movie',
            name: 'Second.mp4',
            isFolder: false,
            size: 5,
            mimeType: 'video/mp4',
          ),
        ],
      ),
    );

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Select Movie.mp4 for playlist'), findsOneWidget);
    expect(find.byTooltip('Select Second.mp4 for playlist'), findsOneWidget);
    expect(find.byTooltip('Select Song.mp3 for playlist'), findsNothing);

    await tester.tap(find.byTooltip('Select Movie.mp4 for playlist'));
    await tester.tap(find.byTooltip('Select Second.mp4 for playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Create playlist (2)'), findsOneWidget);

    await tester.tap(find.text('Create playlist (2)'));
    await tester.pumpAndSettle();
    expect(find.text('M3U8 playlist is running'), findsOneWidget);
    expect(find.textContaining('2 MP4 files'), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('Movie.m3u8'),
    );

    await tester.tap(find.text('Stop serving'));
    await tester.pumpAndSettle();
  });

  testWidgets('shows provider setup and switches storage providers', (
    tester,
  ) async {
    final store = _MemoryConfigStore();
    await _pumpHome(tester, store: store);

    expect(find.text('Connect S3-compatible storage'), findsOneWidget);

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.text('Connect your Google Drive'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);

    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();

    final settingsDialog = find.byType(AlertDialog);
    expect(find.text('Google Drive settings'), findsOneWidget);
    expect(
      find.descendant(
        of: settingsDialog,
        matching: find.text('S3-compatible storage'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: settingsDialog,
        matching: find.text('OAuth 2.0 Desktop client ID'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('offers Google reauthentication after a revoked token', (
    tester,
  ) async {
    final store = _MemoryConfigStore(
      accounts: [_account('reader@example.com', 'Reader')],
    );
    await _pumpHome(
      tester,
      store: store,
      drive: _MemoryGoogleDriveService(
        store,
        listError: const GoogleReauthenticationRequired(),
      ),
    );

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.text(GoogleReauthenticationRequired.message), findsOneWidget);
    await tester.tap(find.text('Reconnect Google'));
    await tester.pumpAndSettle();

    expect(find.text('Google Drive settings'), findsOneWidget);
  });

  testWidgets('shows provider setup instructions in Help & setup', (
    tester,
  ) async {
    final store = _MemoryConfigStore();
    await _pumpHome(tester, store: store);

    await tester.tap(find.text('Help & setup'));
    await tester.pumpAndSettle();

    expect(find.text('CloudShelf help'), findsOneWidget);
    expect(
      find.textContaining('same client ID works for every Google account'),
      findsOneWidget,
    );
    expect(find.text('Browse and transfer files'), findsOneWidget);
  });

  testWidgets('switches between connected Google Drive accounts', (
    tester,
  ) async {
    final store = _MemoryConfigStore(
      accounts: [
        _account('first@example.com', 'First account'),
        _account('second@example.com', 'Second account'),
      ],
    );
    await _pumpHome(tester, store: store);

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();
    expect(find.text('2 accounts connected'), findsOneWidget);
    expect(store.activeId, 'first@example.com');

    await tester.tap(find.byTooltip('Switch Google Drive account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('second@example.com').last);
    await tester.pumpAndSettle();

    expect(store.activeId, 'second@example.com');

    await tester.tap(find.byTooltip('Remove current Google account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove account'));
    await tester.pumpAndSettle();

    expect(store.accounts, hasLength(1));
    expect(store.activeId, 'first@example.com');
  });

  testWidgets('switches between saved S3 accounts', (tester) async {
    final store = _MemoryConfigStore(
      s3Profiles: [
        _s3Profile('production', 'Production'),
        _s3Profile('development', 'Development'),
      ],
    );
    await _pumpHome(tester, store: store);

    expect(find.text('2 accounts connected'), findsOneWidget);
    expect(store.activeS3Id, 'production');

    await tester.tap(find.byTooltip('Switch S3 account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Development').last);
    await tester.pumpAndSettle();

    expect(store.activeS3Id, 'development');

    await tester.tap(find.byTooltip('Remove current S3 account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove account'));
    await tester.pumpAndSettle();

    expect(store.s3Profiles, hasLength(1));
    expect(store.activeS3Id, 'production');
  });

  testWidgets('S3 account settings show only fresh S3 fields', (tester) async {
    final store = _MemoryConfigStore(
      s3Profiles: [_s3Profile('existing', 'Existing account')],
    );
    await _pumpHome(tester, store: store);

    await tester.tap(find.byTooltip('Add S3 account'));
    await tester.pumpAndSettle();

    expect(find.text('Add S3 account'), findsOneWidget);
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('S3-compatible storage')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Google Drive')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('OAuth 2.0 Desktop client ID'),
      ),
      findsNothing,
    );

    final dialogFields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(dialogFields.at(2)).controller!.text,
      'us-east-1',
    );
    expect(
      tester.widget<TextField>(dialogFields.at(3)).controller!.text,
      isEmpty,
    );
    expect(
      tester.widget<TextField>(dialogFields.at(4)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('Google Drive settings preserve existing S3 configuration', (
    tester,
  ) async {
    Future<AppConfig?>? settingsResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              settingsResult = showDialog<AppConfig>(
                context: context,
                builder: (_) => const SettingsDialog(
                  config: AppConfig(
                    region: 'us-west-2',
                    bucket: 'existing-bucket',
                    accessKey: 'existing-access-key',
                    secretKey: 'existing-secret-key',
                    sessionToken: '',
                    googleClientId: 'old-client-id',
                    googleClientSecret: 'old-client-secret',
                    s3AccountId: 'existing-profile',
                    s3AccountName: 'Existing profile',
                  ),
                  googleDriveOnly: true,
                ),
              );
            },
            child: const Text('Open settings'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    expect(find.text('Google Drive settings'), findsOneWidget);
    expect(find.text('Google Drive'), findsOneWidget);
    expect(find.text('S3-compatible storage'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, 'new-client-id');
    await tester.tap(find.text('Save settings'));
    await tester.pumpAndSettle();

    final updated = await settingsResult;
    if (updated == null) fail('Saving Google Drive settings returned null');
    expect(updated.googleClientId, 'new-client-id');
    expect(updated.googleClientSecret, 'old-client-secret');
    expect(updated.region, 'us-west-2');
    expect(updated.bucket, 'existing-bucket');
    expect(updated.accessKey, 'existing-access-key');
    expect(updated.s3AccountId, 'existing-profile');
    expect(updated.s3AccountName, 'Existing profile');
  });
}
