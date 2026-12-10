import 'dart:async';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart'
    hide CredentialFormat;
import 'package:affinidi_tdk_vdsp/affinidi_tdk_vdsp.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'test_utils.dart';

const _wait = Duration(seconds: 10);

void main() {
  late MockMediator mockMediator;
  late DidManager verifierDidManager;
  late DidManager holderDidManager;
  late String verifierDid;
  late String holderDid;

  setUp(() async {
    mockMediator = await MockMediator.init(keyType: KeyType.p256);
    verifierDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    holderDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    await mockMediator.addClientForDidManager(verifierDidManager);
    await mockMediator.addClientForDidManager(holderDidManager);
    verifierDid = (await verifierDidManager.getDidDocument()).id;
    holderDid = (await holderDidManager.getDidDocument()).id;
  });

  // Not awaited: a controller nobody listened to never reports closed.
  tearDown(() => unawaited(mockMediator.stopConnections()));

  // A problem report must carry a code. Parsing one without it throws.
  PlainTextMessage problemReportWithoutCode(String to) => PlainTextMessage(
    id: const Uuid().v4(),
    type: ProblemReportMessage.messageType,
    to: [to],
    body: {'comment': 'no code'},
  );

  group('A malformed incoming message', () {
    test(
      'reaches a verifier onError that takes a stack trace, twice',
      () async {
        final errors = StreamController<(Object, StackTrace)>();
        final verifier = VdspVerifier(
          didManager: verifierDidManager,
          mediatorClient: mockMediator.clients[verifierDidManager]!,
        );
        final holderClient = mockMediator.clients[holderDidManager]!;

        verifier.listenForIncomingMessages(
          onDataResponse:
              ({
                required message,
                required presentationAndCredentialsAreValid,
                verifiablePresentation,
                required presentationVerificationResult,
                required credentialVerificationResults,
              }) {},
          onProblemReport: (_) {},
          onError: (Object e, StackTrace s) => errors.add((e, s)),
        );

        await mockMediator.startConnections();

        await holderClient.packAndSendMessage(
          problemReportWithoutCode(verifierDid),
        );
        await holderClient.packAndSendMessage(
          problemReportWithoutCode(verifierDid),
        );
        final reported = await errors.stream.take(2).toList().timeout(_wait);
        expect(reported, hasLength(2));
      },
    );

    test('reaches the holder onError, twice', () async {
      final errors = StreamController<Object>();
      final holder = VdspHolder(
        didManager: holderDidManager,
        mediatorClient: mockMediator.clients[holderDidManager]!,
        featureDisclosures: FeatureDiscoveryHelper.vdspHolderDisclosures,
      );
      final verifierClient = mockMediator.clients[verifierDidManager]!;

      holder.listenForIncomingMessages(
        onDataRequest: (_) {},
        onProblemReport: (_) {},
        onError: errors.add,
      );

      await mockMediator.startConnections();

      await verifierClient.packAndSendMessage(
        problemReportWithoutCode(holderDid),
      );
      await verifierClient.packAndSendMessage(
        problemReportWithoutCode(holderDid),
      );
      final reported = await errors.stream.take(2).toList().timeout(_wait);
      expect(reported, hasLength(2));
    });
  });
}
