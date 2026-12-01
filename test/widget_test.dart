import 'package:cloud_storage_client/main.dart';
import 'package:cloud_storage_client/models/cloud_file.dart';
import 'package:cloud_storage_client/services/google_drive_service.dart';
import 'package:cloud_storage_client/services/secure_config_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryConfigStore extends SecureConfigStore {
  _MemoryConfigStore({List<GoogleSession> accounts = const []})
    : accounts = List.of(accounts),
      activeId = accounts.firstOrNull?.accountId;

  final List<GoogleSession> accounts;
  String? activeId;

  @override
  Future<AppConfig> readConfig() async => AppConfig.empty;

  @override
  Future<bool> hasGoogleSession() async => activeGoogleAccountSync != null;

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
  _MemoryGoogleDriveService(super.store);

  @override
  Future<List<CloudFile>> list(String folderId) async => const [];

  @override
  void close() {}
}

GoogleSession _account(String email, String name) => GoogleSession(
  accountId: email.toLowerCase(),
  email: email,
  displayName: name,
  accessToken: 'token-$email',
  refreshToken: 'refresh-$email',
  expiresAt: DateTime.utc(2030),
);

Future<void> _pumpHome(
  WidgetTester tester, {
  required _MemoryConfigStore store,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: StorageHomePage(
        store: store,
        drive: _MemoryGoogleDriveService(store),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows provider setup and switches storage providers', (
    tester,
  ) async {
    final store = _MemoryConfigStore();
    await _pumpHome(tester, store: store);

    expect(find.text('Connect an S3 bucket'), findsOneWidget);

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.text('Connect your Google Drive'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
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
}
