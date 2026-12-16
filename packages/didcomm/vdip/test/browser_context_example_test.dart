import 'dart:convert';
import 'dart:io';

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

    test('a served page can post one decision, before it expires', () {
      final start = DateTime.utc(2026, 1, 1);
      addTearDown(verificationSessions.clear);

      final state = startVerificationSession(
        token: 'token-1',
        verified: true,
        now: start,
      );
      expect(takeVerificationSession(state, now: start), isNotNull);
      expect(takeVerificationSession(state, now: start), isNull);
      expect(takeVerificationSession(null, now: start), isNull);

      final expiring = startVerificationSession(
        token: 'token-1',
        verified: true,
        now: start,
      );
      expect(
        takeVerificationSession(
          expiring,
          now: start.add(verificationSessionLifetime),
        ),
        isNull,
      );

      // Starting a session removes the ones that expired.
      startVerificationSession(token: 'token-1', verified: true, now: start);
      startVerificationSession(
        token: 'token-2',
        verified: true,
        now: start.add(verificationSessionLifetime),
      );
      expect(verificationSessions, hasLength(1));
    });
  });

  group('verification server', () {
    const holderToken =
        'eyJhbGciOiJFUzI1NiJ9.eyJub25jZSI6Im5vbmNlLTEifQ.c2lnbmF0dXJl';
    late String secret;
    late HttpServer issuer;
    late HttpServer verifier;
    late List<({String? secret, Map<String, String> body})> callbacks;
    late String origin;

    setUp(() async {
      secret = newCallbackSecret();
      callbacks = [];

      // Stands in for the Issuer Server and records each callback.
      issuer = await HttpServer.bind('localhost', 0);
      issuer.listen((request) async {
        callbacks.add((
          secret: request.headers.value(callbackSecretHeader),
          body: Uri.splitQueryString(await utf8.decoder.bind(request).join()),
        ));
        await request.response.close();
      });

      verifier = await startVerificationServer(
        callbackSecret: secret,
        port: 0,
        issuerCallbackUrl: Uri.parse(
          'http://localhost:${issuer.port}/verification-callback',
        ),
      );
      origin = 'http://localhost:${verifier.port}';
    });

    tearDown(() async {
      await verifier.close(force: true);
      await issuer.close(force: true);
      verificationSessions.clear();
    });

    Future<HttpClientResponse> send(
      String method,
      String path, {
      Map<String, String>? query,
      String? fromOrigin,
      Map<String, String>? form,
    }) async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.openUrl(
        method,
        Uri.parse(origin).replace(path: path, queryParameters: query),
      );
      if (fromOrigin != null) {
        request.headers.set('origin', fromOrigin);
      }
      if (form != null) {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        request.write(Uri(queryParameters: form).query);
      }
      return request.close();
    }

    Future<int> decide(Map<String, String> form, {String? fromOrigin}) async {
      final response = await send(
        'POST',
        '/decision',
        fromOrigin: fromOrigin ?? origin,
        form: form,
      );
      await response.drain<void>();
      return response.statusCode;
    }

    Future<String> openPage() async {
      final response = await send(
        'GET',
        '/verify',
        query: {'token': holderToken},
      );
      expect(response.statusCode, HttpStatus.ok);
      final html = await utf8.decoder.bind(response).join();
      final state = RegExp('data-state="([^"]+)"').firstMatch(html)?.group(1);
      expect(state, isNotNull, reason: 'the page carries a state');
      return state!;
    }

    test(
      'a decision posted without opening the page does not reach the issuer',
      () async {
        expect(
          await decide({'token': holderToken, 'verified': 'true'}),
          HttpStatus.forbidden,
        );
        expect(
          await decide({'state': newCallbackSecret(), 'approved': 'true'}),
          HttpStatus.forbidden,
        );
        expect(callbacks, isEmpty);
      },
    );

    test(
      'a decision from another origin is refused and leaves the page usable',
      () async {
        final state = await openPage();
        final approval = {'state': state, 'approved': 'true'};

        expect(
          await decide(approval, fromOrigin: 'http://attacker.example'),
          HttpStatus.forbidden,
        );
        expect(
          await decide(approval, fromOrigin: 'null'),
          HttpStatus.forbidden,
        );
        expect(callbacks, isEmpty);

        expect(await decide(approval), HttpStatus.ok);
        expect(callbacks, hasLength(1));
      },
    );

    test('a served page reports once, with the secret and the token it was '
        'opened with', () async {
      final state = await openPage();

      expect(
        await decide({
          'state': state,
          'approved': 'true',
          'token': 'another-token',
        }),
        HttpStatus.ok,
      );
      expect(callbacks, hasLength(1));
      expect(callbacks.single.secret, secret);
      expect(callbacks.single.body, {'token': holderToken, 'verified': 'true'});

      expect(
        await decide({'state': state, 'approved': 'true'}),
        HttpStatus.forbidden,
      );
      expect(callbacks, hasLength(1));
    });

    test('a denied page reports verified false', () async {
      final state = await openPage();

      expect(
        await decide({'state': state, 'approved': 'false'}),
        HttpStatus.ok,
      );
      expect(callbacks.single.body['verified'], 'false');
    });

    test('the page cannot be framed or cached', () async {
      final response = await send(
        'GET',
        '/verify',
        query: {'token': holderToken},
      );
      await response.drain<void>();

      expect(response.headers.value('x-frame-options'), 'DENY');
      expect(
        response.headers.value('content-security-policy'),
        "frame-ancestors 'none'",
      );
      expect(response.headers.value('cache-control'), 'no-store');
      expect(response.headers.value('referrer-policy'), 'same-origin');
    });
  });
}
