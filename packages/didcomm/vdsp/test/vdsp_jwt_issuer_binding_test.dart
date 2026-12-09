import 'dart:async';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart'
    hide CredentialFormat;
import 'package:affinidi_tdk_vdsp/affinidi_tdk_vdsp.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'test_utils.dart';

/// A JWT credential must be signed by the DID it names as its issuer.
///
/// Without that check, anyone can sign a credential with their own key and
/// name another issuer, and the verifier accepts it.
void main() {
  const holderEmail = 'user@test.com';

  late MockMediator mockMediator;
  late DidManager verifierDidManager;
  late DidManager holderDidManager;
  late DidDocument verifierDidDocument;
  late DidDocument holderDidDocument;
  late DidSigner holderSigner;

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
  });

  Future<DidSigner> createIssuerSigner() async {
    final didManager = await createDidManager(
      didMethod: 'did:key',
      keyType: KeyType.p256,
    );
    final document = await didManager.getDidDocument();

    return didManager.getSigner(document.assertionMethod.first.id);
  }

  /// Signs a JWT VC with [signer] and names [issuerDid] as its issuer.
  Future<JwtVcDataModelV1> signJwtVc({
    required DidSigner signer,
    required String issuerDid,
  }) async {
    final credential = MutableVcDataModelV1(
      context: MutableJsonLdContext.fromJson([
        'https://www.w3.org/2018/credentials/v1',
      ]),
      id: Uri.parse('uuid:${const Uuid().v4()}'),
      type: {'VerifiableCredential'},
      issuer: Issuer.uri(signer.did),
      issuanceDate: DateTime.now().toUtc(),
      credentialSubject: [
        MutableCredentialSubject({
          'id': holderSigner.did,
          'email': holderEmail,
        }),
      ],
    );

    final (header, payload) = JwtVcDataModelV1.vcToJws(
      VcDataModelV1.fromMutable(credential).toJson(),
      signer,
    );

    payload['iss'] = issuerDid;
    (payload['vc'] as Map<String, dynamic>)['issuer'] = issuerDid;

    final signed = await JwtUtil(signer).signJwt(header, payload);

    return JwtDm1Suite().parse(signed.serialized);
  }

  /// Sends [credential] to a [VdspVerifier] in a presentation from the holder
  /// and returns whether the verifier accepted the presentation.
  Future<bool> verifierAccepts(JwtVcDataModelV1 credential) async {
    final completer = Completer<bool>();

    // A JWT VC carries no Data Integrity context, so the presentation adds it
    // for its own proof.
    final vp = await LdVpDm1Suite().issue(
      unsignedData: VpDataModelV1.fromMutable(
        MutableVpDataModelV1(
          context: MutableJsonLdContext.fromJson([
            dmV1ContextUrl,
            'https://w3id.org/security/data-integrity/v2',
          ]),
          id: Uri.parse(const Uuid().v4()),
          type: {'VerifiablePresentation'},
          holder: MutableHolder.uri(holderSigner.did),
          verifiableCredential: [credential],
        ),
      ),
      proofGenerator: DataIntegrityEcdsaJcsGenerator(signer: holderSigner),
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

    VdspVerifier(
      didManager: verifierDidManager,
      mediatorClient: mockMediator.clients[verifierDidManager]!,
    ).listenForIncomingMessages(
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

    return completer.future;
  }

  group('VDSP verifier and JWT VC issuer binding', () {
    test('accepts a JWT VC signed by its own issuer', () async {
      final issuer = await createIssuerSigner();
      final credential = await signJwtVc(signer: issuer, issuerDid: issuer.did);

      expect(await verifierAccepts(credential), isTrue);
    });

    test('rejects a JWT VC whose issuer is not its signer', () async {
      final attacker = await createIssuerSigner();
      final victim = await createIssuerSigner();
      final credential = await signJwtVc(
        signer: attacker,
        issuerDid: victim.did,
      );

      // The signature itself is valid, so the issuer check is what fails.
      expect(await JwtDm1Suite().verifyIntegrity(credential), isFalse);
      expect(await verifierAccepts(credential), isFalse);
    });
  });
}
