import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/cloud_file.dart';
import 'secure_config_store.dart';

class GoogleDriveService {
  GoogleDriveService(this._store) : _client = http.Client();

  static const _driveScope = 'https://www.googleapis.com/auth/drive';
  static final _random = Random.secure();

  final SecureConfigStore _store;
  final http.Client _client;

  Future<void> connect(String clientId, {required String clientSecret}) async {
    if (clientId.isEmpty || !clientId.contains('.apps.googleusercontent.com')) {
      throw const FormatException(
        'Enter a valid Google OAuth Desktop client ID in Provider settings.',
      );
    }
    if (clientSecret.isEmpty) {
      throw const FormatException(
        'Enter the Google OAuth Desktop client secret in Provider settings.',
      );
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
    );
    final verifier = _randomUrlSafe(64);
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomUrlSafe(24);
    final authorizationUri =
        Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
          'client_id': clientId,
          'redirect_uri': redirectUri.toString(),
          'response_type': 'code',
          'scope': _driveScope,
          'access_type': 'offline',
          'prompt': 'select_account consent',
          'state': state,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
        });
    try {
      final launched = await launchUrl(
        authorizationUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw StateError('Could not open the browser for Google sign-in.');
      }

      final callback = await server.first.timeout(const Duration(minutes: 5));
      final parameters = callback.uri.queryParameters;
      final response = callback.response;
      response.headers.contentType = ContentType.html;
      response.write(
        '<!doctype html><title>CloudShelf</title>'
        '<p>Google Drive sign-in finished. You can close this window.</p>',
      );
      await response.close();

      if (parameters['state'] != state) {
        throw const FormatException(
          'Google sign-in returned an invalid state. Please try again.',
        );
      }
      if (parameters['error'] != null) {
        throw Exception(
          'Google sign-in was not completed: ${parameters['error']}.',
        );
      }
      final code = parameters['code'];
      if (code == null || code.isEmpty) {
        throw const FormatException(
          'Google sign-in did not return an authorization code.',
        );
      }

      final tokenResponse = await _client.post(
        Uri.https('oauth2.googleapis.com', '/token'),
        headers: {'content-type': 'application/x-www-form-urlencoded'},
        body: {
          'client_id': clientId,
          'client_secret': clientSecret,
          'code': code,
          'code_verifier': verifier,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri.toString(),
        },
      );
      final tokens = _decodeTokenResponse(tokenResponse);
      final accessToken = tokens['access_token'] as String;
      final profileResponse = await _client.get(
        Uri.https('www.googleapis.com', '/drive/v3/about', {
          'fields': 'user(displayName,emailAddress)',
        }),
        headers: {'authorization': 'Bearer $accessToken'},
      );
      if (profileResponse.statusCode < 200 ||
          profileResponse.statusCode >= 300) {
        throw Exception(
          _googleError(profileResponse.statusCode, profileResponse.body),
        );
      }
      final profile = jsonDecode(profileResponse.body) as Map<String, dynamic>;
      final user = profile['user'] as Map<String, dynamic>?;
      final email = user?['emailAddress'] as String?;
      if (email == null || email.isEmpty) {
        throw const FormatException(
          'Google Drive did not return an account email address.',
        );
      }
      await _store.writeGoogleSession(
        GoogleSession(
          accountId: email.toLowerCase(),
          email: email,
          displayName: user?['displayName'] as String? ?? '',
          accessToken: accessToken,
          refreshToken: tokens['refresh_token'] as String?,
          expiresAt: DateTime.now().add(
            Duration(seconds: tokens['expires_in'] as int? ?? 3600),
          ),
        ),
      );
    } finally {
      await server.close(force: true);
    }
  }

  Future<List<CloudFile>> list(
    String folderId, {
    String? resourceKey,
  }) async {
    final files = <CloudFile>[];
    String? pageToken;
    do {
      final query = <String, String>{
        'q': "'$folderId' in parents and trashed = false",
        'pageSize': '1000',
        'fields': 'nextPageToken,files(id,name,mimeType,size,modifiedTime,resourceKey,shortcutDetails(targetId,targetMimeType,targetResourceKey))',
        'orderBy': 'folder,name',
      };
      final token = pageToken;
      if (token != null) query['pageToken'] = token;
      final response = await _authorizedRequest(
        Uri.https('www.googleapis.com', '/drive/v3/files', query),
        resourceId: folderId,
        resourceKey: resourceKey,
      );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      for (final item in data['files'] as List<dynamic>? ?? const []) {
        files.add(
          CloudFile.fromGoogleDriveJson(
            (item as Map).cast<String, dynamic>(),
          ),
        );
      }
      pageToken = data['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    files.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return files;
  }

  Future<List<int>> download(CloudFile file) async {
    if (file.isShortcut && file.mimeType == null) {
      throw StateError(
        'This Google Drive shortcut has no accessible target.',
      );
    }
    final isGoogleDocument =
        file.mimeType?.startsWith('application/vnd.google-apps.') ?? false;
    final uri = isGoogleDocument
        ? Uri.https('www.googleapis.com', '/drive/v3/files/${file.id}/export', {
            'mimeType': 'application/pdf',
          })
        : Uri.https('www.googleapis.com', '/drive/v3/files/${file.id}', {
            'alt': 'media',
          });
    final response = await _authorizedRequest(
      uri,
      resourceId: file.id,
      resourceKey: file.resourceKey,
    );
    return response.bodyBytes;
  }

  Future<void> upload(
    File file,
    String folderId, {
    String? folderResourceKey,
  }) async {
    final metadata = jsonEncode({
      'name': file.uri.pathSegments.last,
      'parents': [folderId],
    });
    final session = await _accessToken();
    final boundary = 'cloudshelf_${_randomUrlSafe(32)}';
    final prefix = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$metadata\r\n'
      '--$boundary\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final suffix = utf8.encode('\r\n--$boundary--');
    final request =
        http.StreamedRequest(
            'POST',
            Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
              'uploadType': 'multipart',
            }),
          )
          ..headers['authorization'] = 'Bearer ${session.accessToken}'
          ..headers['content-type'] = 'multipart/related; boundary=$boundary'
          ..contentLength = await file.length() + prefix.length + suffix.length;
    if (folderResourceKey != null && folderResourceKey.isNotEmpty) {
      request.headers['X-Goog-Drive-Resource-Keys'] =
          '$folderId/$folderResourceKey';
    }
    final responseFuture = _client.send(request);
    request.sink.add(prefix);
    await request.sink.addStream(file.openRead());
    request.sink.add(suffix);
    await request.sink.close();
    final streamedResponse = await responseFuture;
    final response = await http.Response.fromStream(streamedResponse);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_googleError(response.statusCode, response.body));
    }
  }

  Future<http.Response> _authorizedRequest(
    Uri uri, {
    String? resourceId,
    String? resourceKey,
  }) async {
    final session = await _accessToken();
    final headers = {'authorization': 'Bearer ${session.accessToken}'};
    if (resourceId != null && resourceKey != null && resourceKey.isNotEmpty) {
      headers['X-Goog-Drive-Resource-Keys'] = '$resourceId/$resourceKey';
    }
    final response = await _client.get(
      uri,
      headers: headers,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_googleError(response.statusCode, response.body));
    }
    return response;
  }

  Future<GoogleSession> _accessToken() async {
    var session = await _store.readGoogleSession();
    if (session == null) {
      throw StateError('Connect Google Drive before using this provider.');
    }
    final expiry = session.expiresAt;
    if (expiry != null &&
        expiry.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
      return session;
    }
    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw StateError(
        'Your Google session has expired. Connect Google Drive again.',
      );
    }

    final config = await _store.readConfig();
    final response = await _client.post(
      Uri.https('oauth2.googleapis.com', '/token'),
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: {
        'client_id': config.googleClientId,
        'client_secret': config.googleClientSecret,
        'refresh_token': refreshToken,
        'grant_type': 'refresh_token',
      },
    );
    final tokens = _decodeTokenResponse(response);
    session = GoogleSession(
      accountId: session.accountId,
      email: session.email,
      displayName: session.displayName,
      accessToken: tokens['access_token'] as String,
      refreshToken: tokens['refresh_token'] as String? ?? refreshToken,
      expiresAt: DateTime.now().add(
        Duration(seconds: tokens['expires_in'] as int? ?? 3600),
      ),
    );
    await _store.writeGoogleSession(session);
    return session;
  }

  Map<String, dynamic> _decodeTokenResponse(http.Response response) {
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final description =
          decoded['error_description'] ?? decoded['error'] ?? 'Unknown error';
      throw Exception(
        'Google OAuth failed (${response.statusCode}): $description',
      );
    }
    if (decoded['access_token'] is! String) {
      throw const FormatException(
        'Google OAuth returned a response without an access token.',
      );
    }
    return decoded;
  }

  String _googleError(int statusCode, String body) {
    try {
      final data = jsonDecode(body) as Map<String, dynamic>;
      final error = data['error'];
      final message = error is Map<String, dynamic>
          ? error['message']?.toString()
          : error?.toString();
      if (message != null && message.isNotEmpty) {
        return 'Google Drive request failed ($statusCode): $message';
      }
    } on FormatException {
      // Keep errors concise if the API returned a non-JSON response.
    }
    return 'Google Drive request failed ($statusCode). Check Drive API access and permissions.';
  }

  String _randomUrlSafe(int length) {
    const characters =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return List.generate(
      length,
      (_) => characters[_random.nextInt(characters.length)],
    ).join();
  }

  void close() => _client.close();
}
