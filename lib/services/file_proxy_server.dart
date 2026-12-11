import 'dart:async';
import 'dart:io';

typedef ProxyFileReader = Future<List<int>> Function({int? start, int? end});

class FileProxyServer {
  FileProxyServer._({
    required HttpServer server,
    required String fileName,
    required int? size,
    required String contentType,
    required ProxyFileReader read,
  }) : _server = server,
       _fileName = fileName,
       _size = size,
       _contentType = contentType,
       _reader = read {
    _subscription = _server.listen(_handleRequest);
  }

  static Future<FileProxyServer> start({
    required String fileName,
    required int? size,
    required String contentType,
    required ProxyFileReader read,
  }) async {
    if (size != null && size < 0) {
      throw FormatException('Invalid size for "$fileName".');
    }
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    return FileProxyServer._(
      server: server,
      fileName: fileName,
      size: size,
      contentType: contentType,
      read: read,
    );
  }

  final HttpServer _server;
  final String _fileName;
  final int? _size;
  final String _contentType;
  final ProxyFileReader _reader;
  late final StreamSubscription<HttpRequest> _subscription;
  List<int>? _unknownSizeBytes;
  Future<List<int>>? _unknownSizeDownload;

  Uri get uri => Uri(
    scheme: 'http',
    host: '0.0.0.0',
    port: _server.port,
    pathSegments: [_fileName],
  );

  Future<void> close() async {
    await _subscription.cancel();
    await _server.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    if (request.uri.pathSegments.length != 1 ||
        request.uri.pathSegments.single != _fileName) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      await response.close();
      return;
    }

    var size = _size;
    List<int>? unknownSizeBytes;
    if (size == null) {
      try {
        unknownSizeBytes = await _loadUnknownSizeFile();
        size = unknownSizeBytes.length;
      } catch (_) {
        await _writeBadGateway(response);
        return;
      }
    }

    final rangeHeader = request.headers.value('if-range') == null
        ? request.headers.value(HttpHeaders.rangeHeader)
        : null;
    final parsedRange = rangeHeader == null
        ? null
        : _parseRange(rangeHeader, size);
    if (parsedRange?.unsatisfiable == true) {
      response.statusCode = 416;
      response.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.contentRangeHeader, 'bytes */$size')
        ..set(HttpHeaders.contentLengthHeader, '0');
      await response.close();
      return;
    }

    final range = parsedRange?.range;
    final isPartial = range != null;
    final start = range?.start ?? 0;
    final end = range?.end ?? (size == 0 ? -1 : size - 1);
    final contentLength = isPartial ? end - start + 1 : size;
    List<int>? bytes;
    if (request.method == 'GET') {
      try {
        if (unknownSizeBytes != null) {
          bytes = isPartial
              ? unknownSizeBytes.sublist(start, end + 1)
              : unknownSizeBytes;
        } else {
          bytes = isPartial
              ? await _reader(start: start, end: end)
              : await _reader();
        }
        if (bytes.length != contentLength) {
          throw StateError(
            'The storage provider returned ${bytes.length} bytes; '
            '$contentLength bytes were expected.',
          );
        }
      } catch (_) {
        await _writeBadGateway(response);
        return;
      }
    }

    response.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentTypeHeader, _contentType)
      ..set(
        'content-disposition',
        "inline; filename*=UTF-8''${Uri.encodeComponent(_fileName)}",
      )
      ..set(HttpHeaders.contentLengthHeader, contentLength.toString());
    if (isPartial) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$size',
      );
    }
    response.statusCode = isPartial ? HttpStatus.partialContent : HttpStatus.ok;
    if (bytes != null) response.add(bytes);
    await response.close();
  }

  Future<void> _writeBadGateway(HttpResponse response) async {
    response
      ..statusCode = HttpStatus.badGateway
      ..headers.contentType = ContentType.text
      ..write('The storage provider could not serve this file.');
    await response.close();
  }

  Future<List<int>> _loadUnknownSizeFile() {
    final cached = _unknownSizeBytes;
    if (cached != null) return Future.value(cached);
    return _unknownSizeDownload ??= _reader()
        .then((bytes) {
          _unknownSizeBytes = bytes;
          return bytes;
        })
        .whenComplete(() => _unknownSizeDownload = null);
  }

  _ParsedRange _parseRange(String header, int size) {
    final match = RegExp(
      r'^bytes=(\d*)-(\d*)$',
      caseSensitive: false,
    ).firstMatch(header.trim());
    if (match == null || (match[1]!.isEmpty && match[2]!.isEmpty)) {
      return const _ParsedRange.invalid();
    }

    final first = match[1]!.isEmpty ? null : int.tryParse(match[1]!);
    final last = match[2]!.isEmpty ? null : int.tryParse(match[2]!);
    if ((match[1]!.isNotEmpty && first == null) ||
        (match[2]!.isNotEmpty && last == null)) {
      return const _ParsedRange.invalid();
    }
    if (size == 0) return const _ParsedRange.unsatisfiable();

    if (first == null) {
      if (last == 0) return const _ParsedRange.unsatisfiable();
      return _ParsedRange(
        _ByteRange(last! >= size ? 0 : size - last, size - 1),
      );
    }
    if (first >= size || (last != null && last < first)) {
      return const _ParsedRange.unsatisfiable();
    }
    return _ParsedRange(
      _ByteRange(first, last == null || last >= size ? size - 1 : last),
    );
  }
}

class _ByteRange {
  const _ByteRange(this.start, this.end);

  final int start;
  final int end;
}

class _ParsedRange {
  const _ParsedRange(this.range) : unsatisfiable = false;
  const _ParsedRange.invalid() : range = null, unsatisfiable = false;
  const _ParsedRange.unsatisfiable() : range = null, unsatisfiable = true;

  final _ByteRange? range;
  final bool unsatisfiable;
}
