import 'package:cloud_storage_client/main.dart';
import 'package:cloud_storage_client/services/secure_config_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryConfigStore extends SecureConfigStore {
  @override
  Future<AppConfig> readConfig() async => AppConfig.empty;

  @override
  Future<bool> hasGoogleSession() async => false;
}

void main() {
  testWidgets('shows provider setup and switches storage providers', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: StorageHomePage(store: _MemoryConfigStore())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect an S3 bucket'), findsOneWidget);

    await tester.tap(find.text('Google Drive'));
    await tester.pumpAndSettle();

    expect(find.text('Connect your Google Drive'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
  });
}
