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

  // A problem report must carry a code. Parsing one without it throws.
  PlainTextMessage problemReportWithoutCode(String to) => PlainTextMessage(
    id: const Uuid().v4(),
    type: ProblemReportMessage.messageType,
    to: [to],
    body: {'comment': 'no code'},
  );

  VdipIssuer newIssuer() => VdipIssuer(
    didManager: issuerDidManager,
    mediatorClient: mockMediator.clients[issuerDidManager]!,
    featureDisclosures: FeatureDiscoveryHelper.vdipIssuerDisclosures,
  );

  VdipHolder newHolder() => VdipHolder(
    didManager: holderDidManager,
    mediatorClient: mockMediator.clients[holderDidManager]!,
  );

  Future<void> requestCredential(VdipHolder holder, String challenge) =>
      holder.requestCredential(
        issuerDid: issuerDid,
        options: RequestCredentialsOptions(
          proposalId: 'well-formed',
          challenge: challenge,
        ),
      );

  group('A malformed incoming message', () {
    test('reaches the issuer onError as the parse error, and the issuer keeps '
        'listening', () async {
      final error = Completer<(Object, StackTrace)>();
      final request = Completer<String?>();
      final holder = newHolder();

      newIssuer().listenForIncomingMessages(
        onRequestToIssueCredential:
            ({
              required message,
              challenge,
              assertionValidationResult,
              holderDidFromAssertion,
            }) => request.complete(challenge),
        onProblemReport: (_) {},
        onError: (Object e, StackTrace s) => error.complete((e, s)),
      );

      await mockMediator.startConnections();

      await holder.mediatorClient.packAndSendMessage(
        problemReportWithoutCode(issuerDid),
      );
      final (reported, stackTrace) = await error.future.timeout(_wait);
      expect(reported, isA<TypeError>());
      expect(stackTrace.toString(), isNotEmpty);

      await requestCredential(holder, 'still-listening');
      expect(await request.future.timeout(_wait), 'still-listening');
    });

    test('reaches the holder onError as the parse error, and the holder keeps '
        'listening', () async {
      final errors = StreamController<Object>();
      final issued = Completer<String>();
      final issuerClient = mockMediator.clients[issuerDidManager]!;

      newHolder().listenForIncomingMessages(
        onCredentialsIssuanceResponse: (message) => issued.complete(message.id),
        onProblemReport: (_) {},
        onError: errors.add,
      );

      await mockMediator.startConnections();

      await issuerClient.packAndSendMessage(
        problemReportWithoutCode(holderDid),
      );
      expect(await errors.stream.first.timeout(_wait), isA<TypeError>());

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
    });

    test(
      'without an onError is dropped, and the issuer keeps listening',
      () async {
        final uncaught = <Object>[];
        final request = Completer<String?>();

        unawaited(
          runZonedGuarded(() async {
            final holder = newHolder();
            newIssuer().listenForIncomingMessages(
              onRequestToIssueCredential:
                  ({
                    required message,
                    challenge,
                    assertionValidationResult,
                    holderDidFromAssertion,
                  }) => request.complete(challenge),
              onProblemReport: (_) {},
            );
            await mockMediator.startConnections();
            await holder.mediatorClient.packAndSendMessage(
              problemReportWithoutCode(issuerDid),
            );
            await requestCredential(holder, 'still-listening');
          }, (error, _) => uncaught.add(error)),
        );

        expect(await request.future.timeout(_wait), 'still-listening');
        expect(uncaught, isEmpty);
      },
    );
  });

  group('A request that names a holder but carries no assertion', () {
    test('reaches the issuer as an invalid assertion', () async {
      final request = Completer<(AssertionValidationResult?, String?)>();
      final errors = <Object>[];
      final holder = newHolder();

      newIssuer().listenForIncomingMessages(
        onRequestToIssueCredential:
            ({
              required message,
              challenge,
              assertionValidationResult,
              holderDidFromAssertion,
            }) => request.complete((
              assertionValidationResult,
              holderDidFromAssertion,
            )),
        onError: errors.add,
      );

      await mockMediator.startConnections();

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

      final (result, holderDidFromRequest) = await request.future.timeout(
        _wait,
      );
      expect(result?.isValid, isFalse);
      expect(result?.isSignatureValid, isFalse);
      expect(result?.error, contains('no assertion'));
      expect(holderDidFromRequest, holderDid);
      expect(errors, isEmpty);
    });
  });

  group('An error thrown by an application callback', () {
    test('reaches onError when the callback is async and throws after an '
        'await', () async {
      final error = Completer<Object>();
      final holder = newHolder();

      newIssuer().listenForIncomingMessages(
        onRequestToIssueCredential:
            ({
              required message,
              challenge,
              assertionValidationResult,
              holderDidFromAssertion,
            }) async {
              await Future<void>.delayed(Duration.zero);
              throw StateError('issuance failed');
            },
        onError: error.complete,
      );

      await mockMediator.startConnections();
      await requestCredential(holder, 'async');

      expect(
        await error.future.timeout(_wait),
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'issuance failed',
        ),
      );
    });

    test('reaches onError when the callback throws synchronously', () async {
      final error = Completer<Object>();
      final holder = newHolder();

      newIssuer().listenForIncomingMessages(
        onRequestToIssueCredential:
            ({
              required message,
              challenge,
              assertionValidationResult,
              holderDidFromAssertion,
            }) => throw StateError('issuance failed'),
        onError: error.complete,
      );

      await mockMediator.startConnections();
      await requestCredential(holder, 'sync');

      expect(
        await error.future.timeout(_wait),
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'issuance failed',
        ),
      );
    });

    test('without an onError is reported to the zone as uncaught', () async {
      final uncaught = Completer<Object>();

      unawaited(
        runZonedGuarded(
          () async {
            final holder = newHolder();
            newIssuer().listenForIncomingMessages(
              onRequestToIssueCredential:
                  ({
                    required message,
                    challenge,
                    assertionValidationResult,
                    holderDidFromAssertion,
                  }) => throw StateError('issuance failed'),
            );
            await mockMediator.startConnections();
            await requestCredential(holder, 'sync');
          },
          (error, _) {
            if (!uncaught.isCompleted) uncaught.complete(error);
          },
        ),
      );

      expect(
        await uncaught.future.timeout(_wait),
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'issuance failed',
        ),
      );
    });

    test('thrown by onError itself is reported to the zone, and the issuer '
        'keeps listening', () async {
      final uncaught = Completer<Object>();
      final request = Completer<String?>();

      unawaited(
        runZonedGuarded(
          () async {
            final holder = newHolder();
            newIssuer().listenForIncomingMessages(
              onRequestToIssueCredential:
                  ({
                    required message,
                    challenge,
                    assertionValidationResult,
                    holderDidFromAssertion,
                  }) => request.complete(challenge),
              onProblemReport: (_) {},
              onError: (Object _) => throw StateError('onError failed'),
            );
            await mockMediator.startConnections();
            await holder.mediatorClient.packAndSendMessage(
              problemReportWithoutCode(issuerDid),
            );
            await requestCredential(holder, 'still-listening');
          },
          (error, _) {
            if (!uncaught.isCompleted) uncaught.complete(error);
          },
        ),
      );

      expect(
        await uncaught.future.timeout(_wait),
        isA<StateError>().having((e) => e.message, 'message', 'onError failed'),
      );
      expect(await request.future.timeout(_wait), 'still-listening');
    });
  });
}
