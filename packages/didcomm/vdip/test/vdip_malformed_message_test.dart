import 'dart:async';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart';
import 'package:affinidi_tdk_vdip/affinidi_tdk_vdip.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'test_utils.dart';

const _wait = Duration(seconds: 10);

void main() {
  late MockMediator mockMediator;
  late DidManager issuerDidManager;
  late DidManager holderDidManager;
  late String issuerDid;
  late String holderDid;

  setUp(() async {
    mockMediator = await MockMediator.init(keyType: KeyType.p256);
    issuerDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    holderDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    await mockMediator.addClientForDidManager(issuerDidManager);
    await mockMediator.addClientForDidManager(holderDidManager);
    issuerDid = (await issuerDidManager.getDidDocument()).id;
    holderDid = (await holderDidManager.getDidDocument()).id;
  });

  // Not awaited: a controller nobody listened to never reports closed.
  tearDown(() => unawaited(mockMediator.stopConnections()));

  group('A malformed incoming message', () {
    test(
      'reaches the issuer onError, and the issuer keeps listening',
      () async {
        final error = Completer<(Object, StackTrace)>();
        final request = Completer<String?>();
        final issuer = VdipIssuer(
          didManager: issuerDidManager,
          mediatorClient: mockMediator.clients[issuerDidManager]!,
          featureDisclosures: FeatureDiscoveryHelper.vdipIssuerDisclosures,
        );
        final holder = VdipHolder(
          didManager: holderDidManager,
          mediatorClient: mockMediator.clients[holderDidManager]!,
        );

        issuer.listenForIncomingMessages(
          onRequestToIssueCredential:
              ({
                required message,
                challenge,
                assertionValidationResult,
                holderDidFromAssertion,
              }) => request.complete(challenge),
          onError: (Object e, StackTrace s) => error.complete((e, s)),
        );

        await mockMediator.startConnections();

        // A request for a named holder must carry an assertion. This one has
        // none.
        await holder.mediatorClient.packAndSendMessage(
          VdipRequestIssuanceMessage(
            id: const Uuid().v4(),
            to: [issuerDid],
            body: VdipRequestIssuanceMessageBody(
              proposalId: 'no-assertion',
              holderDid: holderDid,
            ),
          ),
        );
        final (_, stackTrace) = await error.future.timeout(_wait);
        expect(stackTrace.toString(), isNotEmpty);

        await holder.requestCredential(
          issuerDid: issuerDid,
          options: const RequestCredentialsOptions(
            proposalId: 'well-formed',
            challenge: 'still-listening',
          ),
        );
        expect(await request.future.timeout(_wait), 'still-listening');
      },
    );

    test(
      'reaches the holder onError, and the holder keeps listening',
      () async {
        final errors = StreamController<Object>();
        final issued = Completer<String>();
        final holder = VdipHolder(
          didManager: holderDidManager,
          mediatorClient: mockMediator.clients[holderDidManager]!,
        );
        final issuerClient = mockMediator.clients[issuerDidManager]!;

        holder.listenForIncomingMessages(
          onCredentialsIssuanceResponse: (message) =>
              issued.complete(message.id),
          onProblemReport: (_) {},
          onError: errors.add,
        );

        await mockMediator.startConnections();

        // A problem report must carry a code. This one has none.
        await issuerClient.packAndSendMessage(
          PlainTextMessage(
            id: const Uuid().v4(),
            type: ProblemReportMessage.messageType,
            to: [holderDid],
            body: {'comment': 'no code'},
          ),
        );
        await errors.stream.first.timeout(_wait);

        final followUpId = const Uuid().v4();
        await issuerClient.packAndSendMessage(
          PlainTextMessage(
            id: followUpId,
            type: VdipIssuedCredentialMessage.messageType,
            to: [holderDid],
            body: {},
          ),
        );
        expect(await issued.future.timeout(_wait), followUpId);
      },
    );
  });
}
