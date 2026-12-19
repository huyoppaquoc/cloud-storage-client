import 'dart:convert';
import 'dart:io';

import 'package:cloud_storage_client/services/file_proxy_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('serves full and byte-range requests', () async {
    final bytes = List<int>.generate(10, (index) => index);
    var rangeReads = 0;
    final proxy = await FileProxyServer.start(
      fileName: 'clip.mp4',
      size: bytes.length,
      contentType: 'application/octet-stream',
      read: ({int? start, int? end}) async {
        if (start != null) rangeReads++;
        return bytes.sublist(start ?? 0, (end ?? bytes.length - 1) + 1);
      },
    );
    expect(proxy.uri.host, '127.0.0.1');
    final client = HttpClient();
    addTearDown(client.close);
    addTearDown(proxy.close);

    final fullResponse = await client
        .getUrl(
          Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
        )
        .then((request) => request.close());
    expect(fullResponse.statusCode, HttpStatus.ok);
    expect(
      fullResponse.headers.value(HttpHeaders.contentTypeHeader),
      'video/mp4',
    );
    expect(
      fullResponse.headers.value('content-disposition'),
      startsWith('inline;'),
    );
    expect(
      await fullResponse.fold<List<int>>(
        [],
        (list, chunk) => list..addAll(chunk),
      ),
      bytes,
    );

    final rangeRequest = await client.getUrl(
      Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
    );
    rangeRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=2-5');
    final rangeResponse = await rangeRequest.close();
    expect(rangeResponse.statusCode, HttpStatus.partialContent);
    expect(
      rangeResponse.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 2-5/10',
    );
    expect(
      await rangeResponse.fold<List<int>>(
        [],
        (list, chunk) => list..addAll(chunk),
      ),
      [2, 3, 4, 5],
    );

    final openEndedRequest = await client.getUrl(
      Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
    );
    openEndedRequest.headers.set(HttpHeaders.rangeHeader, 'Bytes=5-');
    final openEndedResponse = await openEndedRequest.close();
    expect(openEndedResponse.statusCode, HttpStatus.partialContent);
    expect(
      openEndedResponse.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 5-9/10',
    );
    expect(
      await openEndedResponse.fold<List<int>>(
        [],
        (list, chunk) => list..addAll(chunk),
      ),
      [5, 6, 7, 8, 9],
    );

    final suffixRequest = await client.getUrl(
      Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
    );
    suffixRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=-3');
    final suffixResponse = await suffixRequest.close();
    expect(suffixResponse.statusCode, HttpStatus.partialContent);
    expect(
      await suffixResponse.fold<List<int>>(
        [],
        (list, chunk) => list..addAll(chunk),
      ),
      [7, 8, 9],
    );

    final unsatisfiableRequest = await client.getUrl(
      Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
    );
    unsatisfiableRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=10-');
    final unsatisfiableResponse = await unsatisfiableRequest.close();
    expect(unsatisfiableResponse.statusCode, 416);
    expect(rangeReads, 3);
  });

  test('discovers and caches the size of files without metadata', () async {
    final bytes = [10, 11, 12, 13];
    var fullReads = 0;
    final proxy = await FileProxyServer.start(
      fileName: 'export.pdf',
      size: null,
      contentType: 'application/pdf',
      read: ({int? start, int? end}) async {
        fullReads++;
        return bytes;
      },
    );
    final client = HttpClient();
    addTearDown(client.close);
    addTearDown(proxy.close);

    final request = await client.getUrl(
      Uri.parse(proxy.uri.toString().replaceFirst('0.0.0.0', '127.0.0.1')),
    );
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=1-2');
    final response = await request.close();

    expect(response.statusCode, HttpStatus.partialContent);
    expect(
      response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 1-2/4',
    );
    expect(
      await response.fold<List<int>>([], (list, chunk) => list..addAll(chunk)),
      [11, 12],
    );
    expect(fullReads, 1);
  });

  test('serves an M3U8 playlist alongside the ranged media file', () async {
    final bytes = [10, 11, 12, 13];
    final proxy = await FileProxyServer.start(
      fileName: 'movie clip.mp4',
      playlistName: 'movie clip.m3u8',
      size: bytes.length,
      contentType: 'video/mp4',
      read: ({int? start, int? end}) async =>
          bytes.sublist(start ?? 0, (end ?? bytes.length - 1) + 1),
      playlistEntries: [
        ProxyPlaylistEntry(
          fileName: 'movie clip.mp4',
          size: bytes.length,
          contentType: 'video/mp4',
          read: ({int? start, int? end}) async =>
              bytes.sublist(start ?? 0, (end ?? bytes.length - 1) + 1),
        ),
        ProxyPlaylistEntry(
          fileName: 'second.mp4',
          size: 2,
          contentType: 'video/mp4',
          read: ({int? start, int? end}) async =>
              [20, 21].sublist(start ?? 0, (end ?? 1) + 1),
        ),
      ],
    );
    final client = HttpClient();
    addTearDown(client.close);
    addTearDown(proxy.close);

    final playlistUri = proxy.playlistUri!;
    expect(playlistUri.host, '127.0.0.1');
    final playlistResponse = await client
        .getUrl(playlistUri)
        .then((request) => request.close());
    expect(playlistResponse.statusCode, HttpStatus.ok);
    expect(
      playlistResponse.headers.value(HttpHeaders.contentTypeHeader),
      'application/vnd.apple.mpegurl; charset=utf-8',
    );
    final playlistText = await playlistResponse.transform(utf8.decoder).join();
    expect(
      playlistText,
      '#EXTM3U\r\n'
      '#EXTINF:-1,movie clip.mp4\r\nmedia/0/movie%20clip.mp4\r\n'
      '#EXTINF:-1,second.mp4\r\nmedia/1/second.mp4\r\n',
    );

    final mediaPath = playlistText
        .split('\r\n')
        .firstWhere((line) => line.startsWith('media/'));
    final mediaUri = playlistUri.resolve(mediaPath);
    final request = await client.getUrl(mediaUri);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=1-2');
    final response = await request.close();
    expect(response.statusCode, HttpStatus.partialContent);
    expect(
      await response.fold<List<int>>([], (list, chunk) => list..addAll(chunk)),
      [11, 12],
    );

    final secondMediaPath = playlistText
        .split('\r\n')
        .firstWhere((line) => line == 'media/1/second.mp4');
    final secondMediaUri = playlistUri.resolve(secondMediaPath);
    final secondMediaResponse = await client
        .getUrl(secondMediaUri)
        .then((request) => request.close());
    expect(secondMediaResponse.statusCode, HttpStatus.ok);
    expect(
      await secondMediaResponse.fold<List<int>>(
        [],
        (list, chunk) => list..addAll(chunk),
      ),
      [20, 21],
    );
  });
}
