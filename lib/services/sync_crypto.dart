import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Thrown when payload decryption, authentication, or replay validation fails.
class SyncCryptoException implements Exception {
  final String message;
  const SyncCryptoException(this.message);

  @override
  String toString() => 'SyncCryptoException: $message';
}

/// Pure-Dart cryptographic helpers for LAN peer pairing and authenticated
/// payload encryption using `package:crypto` (HKDF-SHA256, SHA-256 CTR stream
/// cipher, and HMAC-SHA256).
class SyncCrypto {
  const SyncCrypto._();

  static final Random _secureRandom = Random.secure();

  /// Generates [bytes] cryptographically random bytes encoded as base64.
  static String generateNonce([int bytes = 24]) {
    final data = Uint8List(bytes);
    for (var i = 0; i < bytes; i++) {
      data[i] = _secureRandom.nextInt(256);
    }
    return base64Encode(data);
  }

  /// Generates a 32-byte (256-bit) random shared secret encoded as base64.
  static String generateSharedSecret() => generateNonce(32);

  /// Deterministically derives a 6-digit verification code (`000000`–`999999`)
  /// from both peers' IDs and nonces. Sorting by peer ID guarantees both peers
  /// compute the exact same 6 digits regardless of who initiated pairing.
  static String deriveVerificationCode({
    required String idA,
    required String nonceA,
    required String idB,
    required String nonceB,
  }) {
    final transcript = _canonicalTranscript(
      label: 'pulse-pair-code-v1',
      idA: idA,
      nonceA: nonceA,
      idB: idB,
      nonceB: nonceB,
    );
    final digest = sha256.convert(utf8.encode(transcript)).bytes;
    final value = ((digest[0] << 24) |
            (digest[1] << 16) |
            (digest[2] << 8) |
            digest[3]) &
        0x7fffffff;
    final code = value % 1000000;
    return code.toString().padLeft(6, '0');
  }

  /// Deterministically derives a 32-byte shared secret (base64) from both
  /// peers' IDs and nonces.
  static String derivePairingSecret({
    required String idA,
    required String nonceA,
    required String idB,
    required String nonceB,
  }) {
    final transcript = _canonicalTranscript(
      label: 'pulse-pair-secret-v1',
      idA: idA,
      nonceA: nonceA,
      idB: idB,
      nonceB: nonceB,
    );
    final ikm = utf8.encode(transcript);
    final salt = utf8.encode('pulse-training-hub-lan-sync-salt-v1');
    final secretBytes = _hkdfSha256(
      ikm: ikm,
      salt: salt,
      info: utf8.encode('shared-secret'),
      length: 32,
    );
    return base64Encode(secretBytes);
  }

  /// Encrypts [plaintext] using [sharedSecretBase64] with gzip compression and
  /// returns a JSON envelope containing a random 16-byte nonce, UTC millisecond
  /// timestamp, SHA-256 CTR ciphertext, and HMAC-SHA256 authentication tag.
  static String encryptPayload(
    String plaintext,
    String sharedSecretBase64, {
    DateTime? now,
    bool compress = true,
  }) {
    final secret = _decodeSecret(sharedSecretBase64);
    final nonce = Uint8List(16);
    for (var i = 0; i < nonce.length; i++) {
      nonce[i] = _secureRandom.nextInt(256);
    }

    final timestampMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final keys = _deriveMessageKeys(secret, nonce);
    final utf8Bytes = utf8.encode(plaintext);
    final payloadBytes = compress ? gzip.encode(utf8Bytes) : utf8Bytes;
    final ciphertext = _xorCtrStream(keys.encKey, nonce, payloadBytes);
    final tag = _computeTag(keys.macKey, nonce, timestampMs, ciphertext);

    return jsonEncode({
      'v': 1,
      if (compress) 'gz': true,
      'nonce': base64Encode(nonce),
      'ts': timestampMs,
      'ct': base64Encode(ciphertext),
      'tag': base64Encode(tag),
    });
  }

  /// Offloads gzip compression and authenticated encryption to a background
  /// isolate so large telemetry payloads never jank the UI thread.
  static Future<String> encryptPayloadAsync(
    String plaintext,
    String sharedSecretBase64, {
    DateTime? now,
    bool compress = true,
  }) {
    return Isolate.run(
      () => encryptPayload(
        plaintext,
        sharedSecretBase64,
        now: now,
        compress: compress,
      ),
    );
  }

  /// Offloads authenticated decryption and decompression to a background isolate.
  static Future<String> decryptPayloadAsync(
    String envelopeJson,
    String sharedSecretBase64, {
    DateTime? now,
    Duration maxClockSkew = const Duration(minutes: 5),
  }) {
    return Isolate.run(
      () => decryptPayload(
        envelopeJson,
        sharedSecretBase64,
        now: now,
        maxClockSkew: maxClockSkew,
      ),
    );
  }

  /// Verifies the HMAC-SHA256 tag (in constant time) and replay/clock-skew
  /// window, then decrypts and returns the UTF-8 plaintext.
  static String decryptPayload(
    String envelopeJson,
    String sharedSecretBase64, {
    DateTime? now,
    Duration maxClockSkew = const Duration(minutes: 5),
  }) {
    final secret = _decodeSecret(sharedSecretBase64);

    final dynamic decoded;
    try {
      decoded = jsonDecode(envelopeJson);
    } catch (_) {
      throw const SyncCryptoException('Invalid encrypted envelope JSON');
    }
    if (decoded is! Map) {
      throw const SyncCryptoException('Encrypted envelope must be a JSON map');
    }

    final version = (decoded['v'] as num?)?.toInt();
    if (version != 1) {
      throw SyncCryptoException('Unsupported crypto envelope version: $version');
    }

    final nonceB64 = decoded['nonce'];
    final ctB64 = decoded['ct'];
    final tagB64 = decoded['tag'];
    final ts = decoded['ts'];

    if (nonceB64 is! String ||
        ctB64 is! String ||
        tagB64 is! String ||
        ts is! int) {
      throw const SyncCryptoException('Missing required envelope fields');
    }

    final Uint8List nonce;
    final Uint8List ciphertext;
    final Uint8List providedTag;
    try {
      nonce = Uint8List.fromList(base64Decode(nonceB64));
      ciphertext = Uint8List.fromList(base64Decode(ctB64));
      providedTag = Uint8List.fromList(base64Decode(tagB64));
    } catch (_) {
      throw const SyncCryptoException('Invalid base64 in encrypted envelope');
    }

    if (nonce.length != 16 || providedTag.length != 32) {
      throw const SyncCryptoException('Invalid nonce or tag length');
    }

    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    if ((nowMs - ts).abs() > maxClockSkew.inMilliseconds) {
      throw const SyncCryptoException(
        'Envelope timestamp outside allowed clock skew window',
      );
    }

    final keys = _deriveMessageKeys(secret, nonce);
    final expectedTag = _computeTag(keys.macKey, nonce, ts, ciphertext);
    if (!_constantTimeEquals(expectedTag, providedTag)) {
      throw const SyncCryptoException('HMAC verification failed');
    }

    final decryptedBytes = _xorCtrStream(keys.encKey, nonce, ciphertext);
    final isGzipped = decoded['gz'] == true;
    try {
      final rawBytes = isGzipped ? gzip.decode(decryptedBytes) : decryptedBytes;
      return utf8.decode(rawBytes);
    } catch (_) {
      throw const SyncCryptoException('Decrypted payload is not valid UTF-8');
    }
  }

  static String _canonicalTranscript({
    required String label,
    required String idA,
    required String nonceA,
    required String idB,
    required String nonceB,
  }) {
    final cmp = idA.compareTo(idB);
    final firstFirst = cmp < 0 || (cmp == 0 && nonceA.compareTo(nonceB) <= 0);
    final firstId = firstFirst ? idA : idB;
    final firstNonce = firstFirst ? nonceA : nonceB;
    final secondId = firstFirst ? idB : idA;
    final secondNonce = firstFirst ? nonceB : nonceA;
    return '$label|$firstId|$firstNonce|$secondId|$secondNonce';
  }

  static Uint8List _decodeSecret(String sharedSecretBase64) {
    try {
      final bytes = base64Decode(sharedSecretBase64);
      if (bytes.length < 16) {
        throw const SyncCryptoException('Shared secret is too short');
      }
      return Uint8List.fromList(bytes);
    } catch (e) {
      if (e is SyncCryptoException) rethrow;
      throw const SyncCryptoException('Invalid shared secret base64');
    }
  }

  static ({Uint8List encKey, Uint8List macKey}) _deriveMessageKeys(
    Uint8List secret,
    Uint8List nonce,
  ) {
    final okm = _hkdfSha256(
      ikm: secret,
      salt: nonce,
      info: utf8.encode('pulse-lan-sync-msg-keys-v1'),
      length: 64,
    );
    return (
      encKey: Uint8List.sublistView(okm, 0, 32),
      macKey: Uint8List.sublistView(okm, 32, 64),
    );
  }

  static Uint8List _hkdfSha256({
    required List<int> ikm,
    required List<int> salt,
    required List<int> info,
    required int length,
  }) {
    // HKDF-Extract
    final prk = Hmac(sha256, salt).convert(ikm).bytes;
    // HKDF-Expand
    final okm = BytesBuilder(copy: false);
    var previous = <int>[];
    var counter = 1;
    while (okm.length < length) {
      final input = BytesBuilder(copy: false)
        ..add(previous)
        ..add(info)
        ..addByte(counter++);
      previous = Hmac(sha256, prk).convert(input.takeBytes()).bytes;
      okm.add(previous);
    }
    return Uint8List.fromList(okm.takeBytes().sublist(0, length));
  }

  static Uint8List _xorCtrStream(
    Uint8List encKey,
    Uint8List nonce,
    List<int> input,
  ) {
    final out = Uint8List(input.length);
    final hmac = Hmac(sha256, encKey);
    final blockInput = Uint8List(nonce.length + 4)
      ..setRange(0, nonce.length, nonce);
    final bd = ByteData.sublistView(blockInput, nonce.length);
    var offset = 0;
    var blockIndex = 0;
    while (offset < input.length) {
      bd.setUint32(0, blockIndex++, Endian.big);

      final keystream = hmac.convert(blockInput).bytes;
      final chunkLen = min(keystream.length, input.length - offset);
      for (var i = 0; i < chunkLen; i++) {
        out[offset + i] = input[offset + i] ^ keystream[i];
      }
      offset += chunkLen;
    }
    return out;
  }

  static Uint8List _computeTag(
    Uint8List macKey,
    Uint8List nonce,
    int timestampMs,
    Uint8List ciphertext,
  ) {
    final tsBytes = Uint8List(8);
    ByteData.sublistView(tsBytes).setInt64(0, timestampMs, Endian.big);
    final macInput = BytesBuilder(copy: false)
      ..add(nonce)
      ..add(tsBytes)
      ..add(ciphertext);
    return Uint8List.fromList(
      Hmac(sha256, macKey).convert(macInput.takeBytes()).bytes,
    );
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
