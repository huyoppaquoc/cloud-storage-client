import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef ProxyFileReader = Future<List<int>> Function({int? start, int? end});

class ProxyPlaylistEntry {
  const ProxyPlaylistEntry({
    required this.fileName,
    required this.size,
    required this.contentType,
    required this.read,
  });

  final String fileName;
  final int? size;
  final String contentType;
  final ProxyFileReader read;
}

class FileProxyServer {
  FileProxyServer._({
    required HttpServer server,
    required _ProxyMediaFile primaryFile,
    required String? playlistName,
    required List<_ProxyMediaFile> playlistFiles,
  }) : _server = server,
       _primaryFile = primaryFile,
       _playlistName = playlistName,
       _playlistFiles = playlistFiles {
    _subscription = _server.listen(_handleRequest);
  }

  static Future<FileProxyServer> start({
    required String fileName,
    required int? size,
    required String contentType,
    required ProxyFileReader read,
    String? playlistName,
    List<ProxyPlaylistEntry>? playlistEntries,
  }) async {
    if (size != null && size < 0) {
      throw FormatException('Invalid size for "$fileName".');
    }
    final primaryFile = _ProxyMediaFile(
      fileName: fileName,
      size: size,
      contentType: contentType,
      read: read,
    );
    final entries =
        playlistEntries ??
        [
          ProxyPlaylistEntry(
            fileName: fileName,
            size: size,
            contentType: contentType,
            read: read,
          ),
        ];
    final playlistFiles = <_ProxyMediaFile>[];
    for (final entry in entries) {
      if (entry.size != null && entry.size! < 0) {
        throw FormatException('Invalid size for "${entry.fileName}".');
      }
      playlistFiles.add(
        _ProxyMediaFile(
          fileName: entry.fileName,
          size: entry.size,
          contentType: entry.contentType,
          read: entry.read,
        ),
      );
    }
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    return FileProxyServer._(
      server: server,
      primaryFile: primaryFile,
      playlistName: playlistName,
      playlistFiles: playlistFiles,
    );
  }

  final HttpServer _server;
  final _ProxyMediaFile _primaryFile;
  final String? _playlistName;
  final List<_ProxyMediaFile> _playlistFiles;
  late final StreamSubscription<HttpRequest> _subscription;

  Uri get uri => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_primaryFile.fileName],
  );

  Uri? get playlistUri {
    final playlistName = _playlistName;
    if (playlistName == null) return null;
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server.port,
      pathSegments: [playlistName],
    );
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _server.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    final pathSegments = request.uri.pathSegments;
    final isPlaylist =
        _playlistName != null &&
        pathSegments.length == 1 &&
        pathSegments.single == _playlistName;
    final mediaIndex = pathSegments.length == 3 && pathSegments[0] == 'media'
        ? int.tryParse(pathSegments[1])
        : null;
    final _ProxyMediaFile? mediaFile;
    if (pathSegments.length == 1 &&
        pathSegments.single == _primaryFile.fileName) {
      mediaFile = _primaryFile;
    } else if (mediaIndex != null &&
        mediaIndex >= 0 &&
        mediaIndex < _playlistFiles.length &&
        pathSegments[2] == _playlistFiles[mediaIndex].fileName) {
      mediaFile = _playlistFiles[mediaIndex];
    } else {
      mediaFile = null;
    }
    if (!isPlaylist && mediaFile == null) {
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
    if (isPlaylist) {
      final playlist = StringBuffer('#EXTM3U\r\n');
      for (var index = 0; index < _playlistFiles.length; index++) {
        final entry = _playlistFiles[index];
        final mediaPath = Uri(
          pathSegments: ['media', '$index', entry.fileName],
        ).path;
        playlist
          ..write('#EXTINF:-1,${_playlistTitle(entry.fileName)}\r\n')
          ..write('$mediaPath\r\n');
      }
      final bytes = utf8.encode(playlist.toString());
      response.headers
        ..set(
          HttpHeaders.contentTypeHeader,
          'application/vnd.apple.mpegurl; charset=utf-8',
        )
        ..set(HttpHeaders.contentLengthHeader, bytes.length.toString());
      response.statusCode = HttpStatus.ok;
      if (request.method == 'GET') response.add(bytes);
      await response.close();
      return;
    }

    await _serveMediaFile(request, mediaFile!);
  }

  Future<void> _serveMediaFile(
    HttpRequest request,
    _ProxyMediaFile mediaFile,
  ) async {
    final response = request.response;
    var size = mediaFile.size;
    List<int>? unknownSizeBytes;
    if (size == null) {
      try {
        unknownSizeBytes = await mediaFile.loadUnknownSizeFile();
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
              ? await mediaFile.read(start: start, end: end)
              : await mediaFile.read();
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
      ..set(
        HttpHeaders.contentTypeHeader,
        mediaFile.fileName.toLowerCase().endsWith('.mp4')
            ? 'video/mp4'
            : mediaFile.contentType,
      )
      ..set(
        'content-disposition',
        "inline; filename*=UTF-8''${Uri.encodeComponent(mediaFile.fileName)}",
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

  String _playlistTitle(String fileName) =>
      fileName.replaceAll(RegExp(r'[\r\n]'), ' ');

  Future<void> _writeBadGateway(HttpResponse response) async {
    response
      ..statusCode = HttpStatus.badGateway
      ..headers.contentType = ContentType.text
      ..write('The storage provider could not serve this file.');
    await response.close();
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

class _ProxyMediaFile {
  _ProxyMediaFile({
    required this.fileName,
    required this.size,
    required this.contentType,
    required this.read,
  });

  final String fileName;
  final int? size;
  final String contentType;
  final ProxyFileReader read;
  List<int>? _unknownSizeBytes;
  Future<List<int>>? _unknownSizeDownload;

  Future<List<int>> loadUnknownSizeFile() {
    final cached = _unknownSizeBytes;
    if (cached != null) return Future.value(cached);
    return _unknownSizeDownload ??= read()
        .then((bytes) {
          _unknownSizeBytes = bytes;
          return bytes;
        })
        .whenComplete(() => _unknownSizeDownload = null);
  }
}
