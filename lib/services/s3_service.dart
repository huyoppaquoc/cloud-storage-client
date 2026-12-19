import 'dart:io';

import 'package:aws_common/aws_common.dart';
import 'package:aws_signature_v4/aws_signature_v4.dart';
import 'package:xml/xml.dart';

import '../models/cloud_file.dart';
import 'secure_config_store.dart';

class S3Service {
  static final _http1Client = AWSHttpClient()
    ..supportedProtocols = SupportedProtocols.http1;

  S3Service(AppConfig config) : this._(config, _endpointFor(config));

  S3Service._(this.config, this._endpoint)
    : _host = _endpoint.authority,
      _scope = AWSCredentialScope(
        region: config.region,
        service: AWSService.s3,
      ),
      _signer = AWSSigV4Signer(
        credentialsProvider: AWSCredentialsProvider(
          AWSCredentials(
            config.accessKey,
            config.secretKey,
            config.sessionToken.isEmpty ? null : config.sessionToken,
          ),
        ),
      );

  final AppConfig config;
  final Uri _endpoint;
  final String _host;
  final AWSCredentialScope _scope;
  final AWSSigV4Signer _signer;

  Future<List<CloudFile>> list(String prefix) async {
    final files = <CloudFile>[];
    String? continuationToken;
    var truncated = true;
    while (truncated) {
      final query = <String, String>{
        'list-type': '2',
        'prefix': prefix,
        'delimiter': '/',
      };
      final token = continuationToken;
      if (token != null) query['continuation-token'] = token;
      final uri = _requestUri('', query: query);
      final response = await _send(
        AWSHttpRequest.get(uri, headers: {'host': _host}),
      );
      final document = XmlDocument.parse(await response.decodeBody());
      final root = document.rootElement;

      for (final element in root.findAllElements('CommonPrefixes')) {
        final objectPrefix = _childText(element, 'Prefix');
        if (objectPrefix.isEmpty || objectPrefix == prefix) continue;
        final name = objectPrefix
            .substring(prefix.length)
            .replaceFirst('/', '');
        if (name.isNotEmpty) {
          files.add(CloudFile(id: objectPrefix, name: name, isFolder: true));
        }
      }

      for (final element in root.findAllElements('Contents')) {
        final key = _childText(element, 'Key');
        if (key.isEmpty || key == prefix) continue;
        final name = key.substring(prefix.length);
        if (name.isEmpty || name.contains('/')) continue;
        final size = int.tryParse(_childText(element, 'Size'));
        final modifiedText = _childText(element, 'LastModified');
        files.add(
          CloudFile(
            id: key,
            name: name,
            isFolder: false,
            size: size,
            modified: DateTime.tryParse(modifiedText),
          ),
        );
      }

      truncated = _childText(root, 'IsTruncated').toLowerCase() == 'true';
      continuationToken = _childText(root, 'NextContinuationToken');
      if (truncated && continuationToken.isEmpty) {
        throw const FormatException(
          'S3 returned a truncated listing without a continuation token.',
        );
      }
    }
    files.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return files;
  }

  Future<List<int>> download(String key) async {
    final uri = _requestUri(key);
    final response = await _send(
      AWSHttpRequest.get(uri, headers: {'host': _host}),
    );
    return List<int>.from(await response.bodyBytes);
  }

  Future<List<int>> downloadRange(
    String key, {
    required int start,
    required int end,
  }) async {
    final uri = _requestUri(key);
    final response = await _send(
      AWSHttpRequest.get(
        uri,
        headers: {'host': _host, 'range': 'bytes=$start-$end'},
      ),
    );
    final bytes = List<int>.from(await response.bodyBytes);
    if (response.statusCode == HttpStatus.partialContent) return bytes;
    if (response.statusCode == HttpStatus.ok) {
      if (start >= bytes.length) {
        throw const FormatException(
          'S3 returned an object shorter than its listed size.',
        );
      }
      return bytes.sublist(
        start,
        end + 1 > bytes.length ? bytes.length : end + 1,
      );
    }
    throw StateError('S3 returned an unexpected status for a range request.');
  }

  Future<void> upload(File file, String prefix) async {
    final key = '$prefix${file.uri.pathSegments.last}';
    final uri = _requestUri(key);
    final contentLength = await file.length();
    final request = AWSStreamedHttpRequest.put(
      uri,
      body: file.openRead(),
      contentLength: contentLength,
      headers: {
        'host': _host,
        'content-type': 'application/octet-stream',
        'content-length': contentLength.toString(),
      },
    );
    await _send(request);
  }

  Future<AWSBaseHttpResponse> _send(AWSBaseHttpRequest request) async {
    final signed = await _signer.sign(
      request,
      credentialScope: _scope,
      serviceConfiguration: S3ServiceConfiguration(),
    );
    final response = await signed
        .send(client: config.endpoint.trim().isEmpty ? null : _http1Client)
        .response;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.decodeBody();
      throw Exception(_s3Error(response.statusCode, body));
    }
    return response;
  }

  static Uri _endpointFor(AppConfig config) {
    if (config.endpoint.trim().isEmpty) {
      return Uri.https('s3.${config.region}.amazonaws.com', '');
    }

    final endpoint = Uri.tryParse(config.endpoint.trim());
    if (endpoint == null ||
        !endpoint.hasAuthority ||
        endpoint.host.isEmpty ||
        !const {'http', 'https'}.contains(endpoint.scheme) ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw const FormatException(
        'S3 endpoint must be an HTTP or HTTPS URL without credentials, query, or fragment.',
      );
    }
    return endpoint;
  }

  Uri _requestUri(String key, {Map<String, String>? query}) {
    final pathSegments = _endpoint.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    pathSegments.add(config.bucket);
    if (key.isEmpty) {
      pathSegments.add('');
    } else {
      pathSegments.addAll(key.split('/'));
    }
    final path = '/${pathSegments.map(_encodePathSegment).join('/')}';
    final queryString = query == null || query.isEmpty
        ? ''
        : '?${Uri(queryParameters: query).query}';
    return Uri.parse(
      '${_endpoint.scheme}://${_endpoint.authority}$path$queryString',
    );
  }

  String _encodePathSegment(String segment) {
    return Uri.encodeComponent(segment)
        .replaceAll('!', '%21')
        .replaceAll("'", '%27')
        .replaceAll('(', '%28')
        .replaceAll(')', '%29')
        .replaceAll('*', '%2A');
  }

  String _s3Error(int statusCode, String body) {
    try {
      final root = XmlDocument.parse(body).rootElement;
      final code = _childText(root, 'Code');
      final message = _childText(root, 'Message');
      if (message.isNotEmpty) {
        return 'S3-compatible storage request failed ($statusCode)${code.isEmpty ? '' : ' $code'}: $message';
      }
    } on XmlException {
      // Some S3-compatible endpoints return a non-XML error body.
    }
    return 'S3-compatible storage request failed ($statusCode). Check the endpoint, bucket, region, and access permissions.';
  }

  String _childText(XmlNode node, String name) {
    for (final child in node.children.whereType<XmlElement>()) {
      if (child.name.local == name) return child.innerText.trim();
    }
    return '';
  }
}
