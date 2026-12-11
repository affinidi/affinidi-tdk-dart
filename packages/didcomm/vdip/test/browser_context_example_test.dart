import 'dart:convert';

import 'package:test/test.dart';

import '../example/browser_context_example.dart';

void main() {
  group('browser context example', () {
    test('the issuer accepts a result only with the shared secret', () {
      final secret = newCallbackSecret();

      expect(isFromVerificationServer(null, secret), isFalse);
      expect(isFromVerificationServer([], secret), isFalse);
      expect(isFromVerificationServer(['not-the-secret'], secret), isFalse);
      expect(isFromVerificationServer([secret, secret], secret), isFalse);
      expect(isFromVerificationServer(['${secret}x'], secret), isFalse);
      expect(isFromVerificationServer([secret], secret), isTrue);
    });

    test('each run gets a new 32-byte secret', () {
      final first = newCallbackSecret();

      expect(base64Url.decode(first), hasLength(32));
      expect(newCallbackSecret(), isNot(first));
    });

    test('a pending verification can be used once', () {
      pendingVerifications['nonce-1'] = VerificationRequest(
        nonce: 'nonce-1',
        threadId: 'thread-1',
        holderDid: 'did:example:holder',
        email: 'holder@example.com',
      );

      expect(takePendingVerification('nonce-1'), isNotNull);
      expect(takePendingVerification('nonce-1'), isNull);
    });
  });
}
