import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_training_hub/services/sync_crypto.dart';

void main() {
  group('SyncCrypto', () {
    test('generateNonce and generateSharedSecret produce distinct random values', () {
      final n1 = SyncCrypto.generateNonce();
      final n2 = SyncCrypto.generateNonce();
      expect(n1, isNot(equals(n2)));
      expect(base64Decode(n1).length, equals(24));

      final s1 = SyncCrypto.generateSharedSecret();
      final s2 = SyncCrypto.generateSharedSecret();
      expect(s1, isNot(equals(s2)));
      expect(base64Decode(s1).length, equals(32));
    });

    test('deriveVerificationCode and derivePairingSecret are symmetric across peer order', () {
      const idA = 'peer-alpha';
      const idB = 'peer-beta';
      final nonceA = SyncCrypto.generateNonce();
      final nonceB = SyncCrypto.generateNonce();

      final codeAB = SyncCrypto.deriveVerificationCode(
        idA: idA,
        nonceA: nonceA,
        idB: idB,
        nonceB: nonceB,
      );
      final codeBA = SyncCrypto.deriveVerificationCode(
        idA: idB,
        nonceA: nonceB,
        idB: idA,
        nonceB: nonceA,
      );

      expect(codeAB, equals(codeBA));
      expect(codeAB.length, equals(6));
      expect(int.tryParse(codeAB), isNotNull);

      final secretAB = SyncCrypto.derivePairingSecret(
        idA: idA,
        nonceA: nonceA,
        idB: idB,
        nonceB: nonceB,
      );
      final secretBA = SyncCrypto.derivePairingSecret(
        idA: idB,
        nonceA: nonceB,
        idB: idA,
        nonceB: nonceA,
      );

      expect(secretAB, equals(secretBA));
      expect(base64Decode(secretAB).length, equals(32));
    });

    test('encryptPayload and decryptPayload round-trip arbitrary UTF-8 text', () {
      final secret = SyncCrypto.generateSharedSecret();
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      const plaintext = '{"hello":"world","emoji":"🏃‍♂️🚴‍♂️🏊‍♂️"}';

      final envelope = SyncCrypto.encryptPayload(plaintext, secret, now: now);
      final decrypted = SyncCrypto.decryptPayload(
        envelope,
        secret,
        now: now.add(const Duration(seconds: 30)),
      );

      expect(decrypted, equals(plaintext));
    });

    test('decryptPayload rejects tampered ciphertext or tag', () {
      final secret = SyncCrypto.generateSharedSecret();
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final envelope = SyncCrypto.encryptPayload('secret payload', secret, now: now);
      final map = jsonDecode(envelope) as Map<String, dynamic>;

      final ctBytes = base64Decode(map['ct'] as String);
      ctBytes[0] ^= 0xff;
      map['ct'] = base64Encode(ctBytes);

      expect(
        () => SyncCrypto.decryptPayload(jsonEncode(map), secret, now: now),
        throwsA(isA<SyncCryptoException>()),
      );
    });

    test('decryptPayload rejects wrong shared secret', () {
      final secretA = SyncCrypto.generateSharedSecret();
      final secretB = SyncCrypto.generateSharedSecret();
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final envelope = SyncCrypto.encryptPayload('hello', secretA, now: now);

      expect(
        () => SyncCrypto.decryptPayload(envelope, secretB, now: now),
        throwsA(isA<SyncCryptoException>()),
      );
    });

    test('decryptPayload rejects envelopes outside clock skew window', () {
      final secret = SyncCrypto.generateSharedSecret();
      final sentAt = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final envelope = SyncCrypto.encryptPayload('hello', secret, now: sentAt);

      expect(
        () => SyncCrypto.decryptPayload(
          envelope,
          secret,
          now: sentAt.add(const Duration(minutes: 6)),
        ),
        throwsA(isA<SyncCryptoException>()),
      );
    });
  });
}
