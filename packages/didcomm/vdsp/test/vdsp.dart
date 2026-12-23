import 'dart:async';
import 'dart:convert';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart'
    hide CredentialFormat;
import 'package:affinidi_tdk_vdsp/affinidi_tdk_vdsp.dart';
import 'package:dcql/dcql.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'test_utils.dart';

Future<void> main() async {
  const holderEmail = 'user@test.com';
  const verifierDomain = 'test.verifier.com';
  const verifierChallenge = 'c823f1a6-3af6-4cb7-b06a-e1122eb274be';
  const comment = 'Requesting email credential';
  const operation = 'apply-for-service';

  late MockMediator mockMediator;

  late DidManager verifierDidManager;
  late DidManager holderDidManager;

  late DidSigner holderSigner;

  late List<ParsedVerifiableCredential<dynamic>> holderVerifiableCredentials;
  late DcqlCredentialQuery verifierDcql;

  late DidDocument verifierDidDocument;
  late DidDocument holderDidDocument;

  setUp(() async {
    verifierDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );

    holderDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );

    mockMediator = await MockMediator.init(keyType: KeyType.p256);

    await mockMediator.addClientForDidManager(verifierDidManager);
    await mockMediator.addClientForDidManager(holderDidManager);

    verifierDidDocument = await verifierDidManager.getDidDocument();
    holderDidDocument = await holderDidManager.getDidDocument();

    holderSigner = await holderDidManager.getSigner(
      holderDidManager.authentication.first,
    );

    final issuerDidManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );

    final issuerDidDocument = await issuerDidManager.getDidDocument();

    final issuerSigner = await issuerDidManager.getSigner(
      issuerDidDocument.assertionMethod.first.id,
    );

    holderVerifiableCredentials = [
      await generateEmailLdVcV2(
        holderDid: holderSigner.did,
        holderEmail: holderEmail,
        issuerSigner: issuerSigner,
      ),
    ];
  });

  group('VDSP Holder and Verifier Clients Unit Tests', () {
    for (final keyType in [
      KeyType.ed25519,
      KeyType.p256,
      KeyType.p384,
      KeyType.secp256k1,
      // KeyType.p521, not supported by ecdsa
    ]) {
      group(keyType.name, () {
        for (final didMethod in ['did:key', 'did:peer']) {
          group(didMethod, () {
            setUp(() async {
              // DIDComm cannot encrypt with secp256k1 keys, so secp256k1 only
              // signs the credentials and the presentation, and messaging
              // uses p256 DIDs.
              final messagingKeyType = keyType == KeyType.secp256k1
                  ? KeyType.p256
                  : keyType;

              mockMediator = await MockMediator.init(keyType: messagingKeyType);

              final issuerDidManager = await createDidManager(
                didMethod: didMethod,
                keyType: keyType,
              );

              final issuerDidDocument = await issuerDidManager.getDidDocument();

              final issuerSigner = await issuerDidManager.getSigner(
                issuerDidDocument.assertionMethod.first.id,
              );

              verifierDidManager = await createDidManager(
                didMethod: didMethod,
                keyType: messagingKeyType,
              );

              await mockMediator.addClientForDidManager(verifierDidManager);

              holderDidManager = await createDidManager(
                didMethod: didMethod,
                keyType: messagingKeyType,
              );

              await mockMediator.addClientForDidManager(holderDidManager);

              final holderSigningDidManager = keyType == messagingKeyType
                  ? holderDidManager
                  : await createDidManager(
                      didMethod: didMethod,
                      keyType: keyType,
                    );

              holderSigner = await holderSigningDidManager.getSigner(
                holderSigningDidManager.assertionMethod.first,
              );

              // ssi cannot sign a data model v1 presentation that embeds a v2
              // credential with Secp256k1Signature2019, so secp256k1 holders
              // share a v1 credential.
              holderVerifiableCredentials = [
                keyType == KeyType.secp256k1
                    ? await generateEmailLdVcV1(
                        holderDid: holderSigner.did,
                        holderEmail: holderEmail,
                        issuerSigner: issuerSigner,
                      )
                    : await generateEmailLdVcV2(
                        holderDid: holderSigner.did,
                        holderEmail: holderEmail,
                        issuerSigner: issuerSigner,
                      ),
              ];

              verifierDcql = createDataQuery(
                format: CredentialFormat.ldpVc,
                path: ['credentialSubject', 'email'],
              );
            });

            final proofSuits = switch (keyType) {
              KeyType.ed25519 => [
                DataIntegrityProofSuite.eddsaJcs2022,
                // DataIntegrityProofSuite.eddsa_rdfc_2022,
              ],
              KeyType.secp256k1 => [
                DataIntegrityProofSuite.secp256k1Signature2019,
              ],
              _ => [
                DataIntegrityProofSuite.ecdsaJcs2019,
                // DataIntegrityProofSuite.ecdsa_rdfc_2019,
              ],
            };

            for (final verifiablePresentationProofSuite in proofSuits) {
              group(verifiablePresentationProofSuite.value, () {
                for (final verifiablePresentationDataModel in [
                  VerifiableCredentialsDataModel.v1,
                  // Secp256k1Signature2019 is a data model v1 suite only.
                  if (verifiablePresentationProofSuite !=
                      DataIntegrityProofSuite.secp256k1Signature2019)
                    VerifiableCredentialsDataModel.v2,
                ]) {
                  group('data model ${verifiablePresentationDataModel.name}', () {
                    test('VDSP works correctly', () async {
                      final testCompleter = Completer<PlainTextMessage>();

                      final vdspVerifier = VdspVerifier(
                        didManager: verifierDidManager,
                        mediatorClient:
                            mockMediator.clients[verifierDidManager]!,
                      );

                      vdspVerifier.listenForIncomingMessages(
                        onDiscloseMessage: (message) async {
                          final holderDid = message.from!;
                          final body = DiscloseBody.fromJson(message.body!);

                          final unsupportedFeatureDisclosures =
                              FeatureDiscoveryHelper.getUnsupportedFeatures(
                                expectedFeatureDisclosures:
                                    FeatureDiscoveryHelper
                                        .vdspHolderDisclosures,
                                actualFeatureDisclosures: body.disclosures,
                              );

                          if (unsupportedFeatureDisclosures.isNotEmpty) {
                            testCompleter.completeError(
                              Exception(
                                'Holder disclosed unsupported features: $unsupportedFeatureDisclosures',
                              ),
                            );

                            return;
                          }

                          await vdspVerifier.queryHolderData(
                            holderDid: holderDid,
                            dcqlQuery: verifierDcql,
                            comment: comment,
                            operation: operation,
                            proofContext: VdspQueryDataProofContext(
                              challenge: verifierChallenge,
                              domain: verifierDomain,
                            ),
                          );
                        },
                        onDataResponse:
                            ({
                              required VdspDataResponseMessage message,
                              required bool presentationAndCredentialsAreValid,
                              VerifiablePresentation? verifiablePresentation,
                              required VerificationResult
                              presentationVerificationResult,
                              required List<VerificationResult>
                              credentialVerificationResults,
                            }) async {
                              final result =
                                  presentationAndCredentialsAreValid &&
                                  verifiablePresentation
                                          ?.proof
                                          .first
                                          .challenge ==
                                      verifierChallenge &&
                                  verifiablePresentation!
                                          .proof
                                          .first
                                          .domain
                                          ?.first ==
                                      verifierDomain;

                              final body = VdspDataResponseBody.fromJson(
                                message.body!,
                              );

                              if (body.comment != comment) {
                                testCompleter.completeError(
                                  Exception('Comment does not match'),
                                );

                                return;
                              }

                              // Only Data Integrity suites add the Data
                              // Integrity context to a v1 presentation.
                              final presentationContext = verifiablePresentation
                                  ?.context
                                  .toJson();
                              final hasDataIntegrityContext =
                                  presentationContext is List &&
                                  presentationContext.contains(
                                    'https://w3id.org/security/data-integrity/v2',
                                  );
                              final expectsDataIntegrityContext =
                                  verifiablePresentationDataModel ==
                                      VerifiableCredentialsDataModel.v1 &&
                                  verifiablePresentationProofSuite !=
                                      DataIntegrityProofSuite
                                          .secp256k1Signature2019;

                              if (hasDataIntegrityContext !=
                                  expectsDataIntegrityContext) {
                                testCompleter.completeError(
                                  Exception(
                                    'Unexpected presentation @context: $presentationContext',
                                  ),
                                );

                                return;
                              }

                              await vdspVerifier.sendDataProcessingResult(
                                holderDid: message.from!,
                                operation: body.operation,
                                result: {
                                  'success': result,
                                  'email': verifiablePresentation
                                      ?.verifiableCredential
                                      .first
                                      .credentialSubject
                                      .first['email'],
                                },
                              );
                            },
                        onProblemReport: (message) async {
                          testCompleter.completeError(message);
                          await mockMediator.stopConnections();
                        },
                      );

                      final vdspHolder = VdspHolder(
                        didManager: holderDidManager,
                        mediatorClient: mockMediator.clients[holderDidManager]!,
                        featureDisclosures:
                            FeatureDiscoveryHelper.vdspHolderDisclosures,
                      );

                      vdspHolder.listenForIncomingMessages(
                        onFeatureQuery: (message) async {
                          final disclosures = vdspHolder.getDisclosures(
                            queryMessage: message,
                          );

                          await vdspHolder.disclose(
                            queryMessage: message,
                            disclosures: disclosures,
                          );
                        },
                        onDataRequest: (message) async {
                          final queryResult = await vdspHolder
                              .filterVerifiableCredentials(
                                requestMessage: message,
                                verifiableCredentials:
                                    holderVerifiableCredentials,
                              );

                          if (queryResult.dcqlResult?.fulfilled == false) {
                            testCompleter.completeError(
                              Exception(
                                'Holder cannot fulfill the data request',
                              ),
                            );

                            return;
                          }

                          final body = VdspQueryDataBody.fromJson(
                            message.body!,
                          );

                          await vdspHolder.shareData(
                            verifiablePresentationDataModel:
                                verifiablePresentationDataModel,
                            requestMessage: message,
                            verifiableCredentials:
                                queryResult.verifiableCredentials,
                            verifiablePresentationSigner: holderSigner,
                            verifiablePresentationProofSuite:
                                verifiablePresentationProofSuite,
                            comment: body.comment,
                            operation: body.operation,
                          );
                        },
                        onDataProcessingResult: (message) async {
                          final body = VdspDataProcessingResultBody.fromJson(
                            message.body!,
                          );

                          if (body.operation != operation) {
                            testCompleter.completeError(
                              Exception('Operation does not match'),
                            );

                            return;
                          }

                          testCompleter.complete(message);
                          await mockMediator.stopConnections();
                        },
                        onProblemReport: (message) async {
                          testCompleter.complete(message);
                          await mockMediator.stopConnections();
                        },
                      );

                      await mockMediator.startConnections();

                      await vdspVerifier.queryHolderFeatures(
                        holderDid: (await holderDidManager.getDidDocument()).id,
                        featureQueries:
                            FeatureDiscoveryHelper.getFeatureQueriesByDisclosures(
                              FeatureDiscoveryHelper.vdspHolderDisclosures,
                            ),
                      );

                      final actual = await testCompleter.future;
                      final actualResult =
                          actual.body?['result'] as Map<String, dynamic>?;

                      expect(actual, isA<VdspDataProcessingResultMessage>());
                      expect(actualResult?['email'], holderEmail);
                      expect(actualResult?['success'], isTrue);
                    });
                  });
                }
              });
            }
          });
        }
      });
    }
  });

  group('VDSP Verifier Client Unit Tests', () {
    test('Should accept Problem Report', () async {
      final completer = Completer<PlainTextMessage>();
      final messageId = const Uuid().v4();

      final encryptedMessage = await createdEncryptedProblemReportMessage(
        receiverDidManager: verifierDidManager,
        senderDidManager: holderDidManager,
        parentThreadId: messageId,
      );

      final sut = VdspVerifier(
        didManager: verifierDidManager,
        mediatorClient: mockMediator.clients[verifierDidManager]!,
      );

      sut.listenForIncomingMessages(
        onDataResponse: emptyOnDataResponseCallback,
        onProblemReport: completer.complete,
        onError: completer.completeError,
      );

      mockMediator.responseControllers[verifierDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;

      expect(actual, isA<ProblemReportMessage>());
      expect(actual.parentThreadId, messageId);
    });

    test('Should fail if from header is missing', () async {
      final completer = Completer<Object>();

      // Simulate an invalid message format
      final encryptedMessage = await createdEncryptedDataResponseMessage(
        verifierDidManager: verifierDidManager,
        holderDidManager: holderDidManager,
        from: null, // simulate missing 'from' header
      );

      final sut = VdspVerifier(
        didManager: verifierDidManager,
        mediatorClient: mockMediator.clients[verifierDidManager]!,
      );

      sut.listenForIncomingMessages(
        onDataResponse: emptyOnDataResponseCallback,
        onError: (Object error) {
          completer.complete(error);
        },
      );

      mockMediator.responseControllers[verifierDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;

      expect(actual, isA<ArgumentError>());
      expect(
        actual.toString(),
        contains('from header in a Plain Text Message does not match'),
      );
    });

    test('Should fail if body header is missing', () async {
      final completer = Completer<Object>();

      final encryptedMessage = await createdEncryptedDataResponseMessage(
        verifierDidManager: verifierDidManager,
        holderDidManager: holderDidManager,
        from: holderDidDocument.id,
        body: null, // simulate missing 'body' header
      );

      final sut = VdspVerifier(
        didManager: verifierDidManager,
        mediatorClient: mockMediator.clients[verifierDidManager]!,
      );

      sut.listenForIncomingMessages(
        onDataResponse: emptyOnDataResponseCallback,
        onError: (Object error) {
          completer.complete(error);
        },
      );

      mockMediator.responseControllers[verifierDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;

      expect(actual, isA<ArgumentError>());
      expect(
        actual.toString(),
        contains('(responseMessage.body): Must not be null'),
      );
    });

    test('Should detect invalid VP', () async {
      final completer = Completer<bool>();

      final vp = await createVerifiablePresentation(
        didManager: holderDidManager,
        verifiableCredentials: holderVerifiableCredentials,
      );

      final invalidVp = vp.toJson();
      // ignore: avoid_dynamic_calls
      invalidVp['proof']['challenge'] =
          'invalid-challenge'; // simulate invalid vp

      final encryptedMessage = await createdEncryptedDataResponseMessage(
        verifierDidManager: verifierDidManager,
        holderDidManager: holderDidManager,
        from: holderDidDocument.id,
        body: VdspDataResponseBody(
          responseFormat: 'application/json',
          dataResponse: invalidVp,
        ).toJson(),
      );

      final sut = VdspVerifier(
        didManager: verifierDidManager,
        mediatorClient: mockMediator.clients[verifierDidManager]!,
      );

      sut.listenForIncomingMessages(
        onDataResponse:
            ({
              required VdspDataResponseMessage message,
              required bool presentationAndCredentialsAreValid,
              VerifiablePresentation? verifiablePresentation,
              required VerificationResult presentationVerificationResult,
              required List<VerificationResult> credentialVerificationResults,
            }) {
              completer.complete(presentationAndCredentialsAreValid);
            },
        onProblemReport: completer.completeError,
        onError: completer.completeError,
      );

      mockMediator.responseControllers[verifierDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;
      expect(actual, isFalse);
    });

    test('Should detect invalid VC', () async {
      final completer = Completer<bool>();

      final invalidVc = holderVerifiableCredentials.first.toJson();
      // ignore: avoid_dynamic_calls
      invalidVc['credentialSubject']['email'] = 'invalid-email';

      final vp = await createVerifiablePresentation(
        didManager: holderDidManager,
        verifiableCredentials: [UniversalParser.parse(jsonEncode(invalidVc))],
      );

      final encryptedMessage = await createdEncryptedDataResponseMessage(
        verifierDidManager: verifierDidManager,
        holderDidManager: holderDidManager,
        from: holderDidDocument.id,
        body: VdspDataResponseBody(
          responseFormat: 'application/json',
          dataResponse: vp.toJson(),
        ).toJson(),
      );

      final sut = VdspVerifier(
        didManager: verifierDidManager,
        mediatorClient: mockMediator.clients[verifierDidManager]!,
      );

      sut.listenForIncomingMessages(
        onDataResponse:
            ({
              required VdspDataResponseMessage message,
              required bool presentationAndCredentialsAreValid,
              VerifiablePresentation? verifiablePresentation,
              required VerificationResult presentationVerificationResult,
              required List<VerificationResult> credentialVerificationResults,
            }) {
              completer.complete(presentationAndCredentialsAreValid);
            },
        onProblemReport: completer.completeError,
        onError: completer.completeError,
      );

      mockMediator.responseControllers[verifierDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;
      expect(actual, isFalse);
    });
  });

  group('VDSP Holder Client Unit Tests', () {
    test('Should accept Problem Report', () async {
      final completer = Completer<PlainTextMessage>();
      final messageId = const Uuid().v4();

      final sut = VdspHolder(
        didManager: holderDidManager,
        mediatorClient: mockMediator.clients[holderDidManager]!,
        featureDisclosures: FeatureDiscoveryHelper.vdspHolderDisclosures,
      );

      sut.listenForIncomingMessages(
        onDataRequest: emptyOnDataRequestCallback,
        onProblemReport: (message) async {
          completer.complete(message);
          await mockMediator.stopConnections();
        },
        onError: completer.completeError,
      );

      final encryptedMessage = await createdEncryptedProblemReportMessage(
        receiverDidManager: holderDidManager,
        senderDidManager: verifierDidManager,
        parentThreadId: messageId,
      );

      mockMediator.responseControllers[holderDidDocument.id]!.add(
        encryptedMessage.toJson(),
      );

      final actual = await completer.future;

      expect(actual, isA<ProblemReportMessage>());
      expect(actual.parentThreadId, messageId);
    });
  });
}
