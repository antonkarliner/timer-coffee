import 'dart:typed_data';

import 'package:coffee_timer/services/roaster_logo_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

Uint8List _pngWithChunk(String type, List<int> payload) {
  final png = img.encodePng(img.Image(width: 600, height: 300));
  final typeAndData = [...type.codeUnits, ...payload];
  final chunk = Uint8List(payload.length + 12)
    ..setRange(4, 4 + typeAndData.length, typeAndData);
  ByteData.sublistView(chunk)
    ..setUint32(0, payload.length)
    ..setUint32(chunk.length - 4, _crc32(typeAndData));

  const ihdrEnd = 33;
  return (BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(png, 0, ihdrEnd))
        ..add(chunk)
        ..add(Uint8List.sublistView(png, ihdrEnd)))
      .takeBytes();
}

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb88320);
    }
  }
  return crc ^ 0xffffffff;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('enforces byte limits while reading a streamed logo', () async {
    final response = http.StreamedResponse(
      Stream.fromIterable([
        [1, 2],
        [3],
      ]),
      200,
    );
    await expectLater(
      RoasterLogoClient.readBounded(response, limit: 2),
      throwsFormatException,
    );
  });

  test('normalizes ordinary raster logos on this renderer', () async {
    final original = img.Image(width: 600, height: 300);
    final png = Uint8List.fromList(img.encodePng(original));

    final decoded = img.decodePng(
      await RoasterLogoClient.normalizedRaster(png),
    );

    expect(decoded?.width, 512);
    expect(decoded?.height, 256);
  });

  // A zlib stream with an empty payload.
  const compressed = [0x78, 0x9c, 0x03, 0, 0, 0, 0, 1];
  final metadata = {
    'iCCP': [...'Profile'.codeUnits, 0, 0, ...compressed],
    'iTXt': [
      ...'XML:com.adobe.xmp'.codeUnits,
      0,
      0,
      0,
      0,
      0,
      ...'<xmp/>'.codeUnits,
    ],
    'zTXt': [...'Comment'.codeUnits, 0, 0, ...compressed],
  };
  for (final entry in metadata.entries) {
    test('normalizes a PNG containing ${entry.key}', () async {
      final png = _pngWithChunk(entry.key, entry.value);
      final decoded = img.decodePng(
        await RoasterLogoClient.normalizedRaster(png),
      );

      expect(decoded?.width, 512);
      expect(decoded?.height, 256);
    });
  }

  test('removes metadata chunks so the codec never sees them', () async {
    final plain = img.encodePng(img.Image(width: 600, height: 300));
    for (final entry in metadata.entries) {
      final stripped = RoasterLogoClient.stripPngMetadata(
        _pngWithChunk(entry.key, entry.value),
      );
      expect(stripped, plain, reason: entry.key);
    }
  });

  test('returns PNGs without metadata unchanged', () {
    final plain = Uint8List.fromList(
      img.encodePng(img.Image(width: 600, height: 300)),
    );
    expect(identical(RoasterLogoClient.stripPngMetadata(plain), plain), isTrue);
  });

  test('rejects a PNG containing acTL', () async {
    final png = _pngWithChunk('acTL', [0, 0, 0, 1, 0, 0, 0, 0]);
    await expectLater(
      RoasterLogoClient.normalizedRaster(png),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Animated PNG',
        ),
      ),
    );
  });

  test(
    'rejects a PNG chunk whose declared length overruns the buffer',
    () async {
      final png = _pngWithChunk('iCCP', []);
      ByteData.sublistView(png).setUint32(33, png.length);

      await expectLater(
        RoasterLogoClient.normalizedRaster(png),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Truncated PNG',
          ),
        ),
      );
    },
  );
}
