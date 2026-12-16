import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart';
import 'package:affinidi_tdk_vdip/affinidi_tdk_vdip.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  late VdipHolder holder;

  setUp(() async {
    final mockMediator = await MockMediator.init(keyType: KeyType.p256);
    final holderDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    await mockMediator.addClientForDidManager(holderDidManager);
    holder = VdipHolder(
      didManager: holderDidManager,
      mediatorClient: mockMediator.clients[holderDidManager]!,
    );
  });

  Future<String> build(String baseIssuerUrl) => holder.buildBrowserContextUrl(
    switchContextMessage: VdipSwitchContextMessage(
      id: 'switch-1',
      threadId: 'thread-1',
      body: {'base_issuer_url': baseIssuerUrl, 'nonce': 'nonce-1'},
    ),
  );

  group('buildBrowserContextUrl', () {
    for (final url in [
      'https://issuer.example',
      'https://issuer.example/base',
      'http://localhost:8080',
      'http://127.0.0.1:8080',
      'http://[::1]:8080',
    ]) {
      test('accepts $url', () async {
        expect(await build(url), startsWith('$url/vdip/issuance?token='));
      });
    }

    test('accepts an uppercase scheme and host, and lowercases them', () async {
      expect(
        await build('HTTP://LOCALHOST:8080'),
        startsWith('http://localhost:8080/vdip/issuance?token='),
      );
    });

    for (final url in [
      'file:///etc/passwd',
      'http://issuer.example',
      'javascript:alert(1)',
      'myapp://callback',
      'issuer.example',
      'https://user:secret@issuer.example',
      'https://issuer.example/?next=elsewhere',
      'https://issuer.example/#fragment',
      r'http://localhost:8080\@evil.example',
      r'http://localhost\@evil.example',
      'https://issuer.example ',
      'https://issuer.example\n',
      'http://10.0.2.2:8080',
    ]) {
      test('refuses ${Uri.encodeFull(url)}', () {
        expect(build(url), throwsStateError);
      });
    }

    test('its error does not repeat the URL', () {
      expect(
        build('file:///private-path'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            isNot(contains('private-path')),
          ),
        ),
      );
    });
  });
}
