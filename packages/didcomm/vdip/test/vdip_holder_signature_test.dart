import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart';
import 'package:affinidi_tdk_vdip/affinidi_tdk_vdip.dart';
import 'package:selective_disclosure_jwt/selective_disclosure_jwt.dart'
    show Signer;
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'test_utils.dart';

void main() {
  for (final keyType in [KeyType.ed25519, KeyType.p256, KeyType.p384]) {
    for (final didMethod in ['did:key', 'did:peer']) {
      group('VdipIssuer holder signature, ${keyType.name}, $didMethod', () {
        late MockMediator mockMediator;
        late DidManager issuerDidManager;
        late DidManager holderDidManager;
        late DidManager otherDidManager;
        late DidDocument issuerDidDocument;
        late DidDocument holderDidDocument;
        late DidSigner holderSigner;
        late DidSigner otherSigner;
        late VdipIssuer issuer;

        setUp(() async {
          mockMediator = await MockMediator.init(keyType: keyType);

          issuerDidManager = await createDidManager(
            didMethod: didMethod,
            keyType: keyType,
          );
          holderDidManager = await createDidManager(
            didMethod: didMethod,
            keyType: keyType,
          );
          otherDidManager = await createDidManager(
            didMethod: didMethod,
            keyType: keyType,
          );

          await mockMediator.addClientForDidManager(issuerDidManager);
          await mockMediator.addClientForDidManager(holderDidManager);

          issuerDidDocument = await issuerDidManager.getDidDocument();
          holderDidDocument = await holderDidManager.getDidDocument();

          holderSigner = await holderDidManager.getSigner(
            holderDidManager.authentication.first,
          );
          otherSigner = await otherDidManager.getSigner(
            otherDidManager.authentication.first,
          );

          issuer = VdipIssuer(
            didManager: issuerDidManager,
            mediatorClient: mockMediator.clients[issuerDidManager]!,
            featureDisclosures: FeatureDiscoveryHelper.vdipIssuerDisclosures,
          );
        });

        Map<String, dynamic> tokenClaims() {
          final now = DateTime.timestamp().millisecondsSinceEpoch ~/ 1000;
          return {
            'iss': holderDidDocument.id,
            'sub': holderDidDocument.id,
            'nonce': 'nonce-1',
            'threadId': 'thread-1',
            'iat': now,
            'exp': now + 300,
          };
        }

        Future<TokenValidationResult> validate(String token) =>
            issuer.validateHolderToken(
              token: token,
              holderDid: holderDidDocument.id,
              expectedNonce: 'nonce-1',
              expectedThreadId: 'thread-1',
            );

        test('validateHolderToken accepts a token the holder signed', () async {
          final token = await JwtHelper.createAndSignJwt(
            tokenClaims(),
            DidSignerAdapter(holderSigner),
          );

          final result = await validate(token);

          expect(result.isValid, isTrue, reason: result.error);
          expect(result.isSignatureValid, isTrue);
        });

        test(
          'validateHolderToken refuses a token changed after signing',
          () async {
            final token = await JwtHelper.createAndSignJwt(
              tokenClaims(),
              DidSignerAdapter(holderSigner),
            );
            final [header, payload, signature] = token.split('.');
            final claims =
                jsonDecode(
                      utf8.decode(
                        base64Url.decode(base64Url.normalize(payload)),
                      ),
                    )
                    as Map<String, dynamic>;
            claims['exp'] = (claims['exp'] as int) + 86400;
            final changed = base64Url
                .encode(utf8.encode(jsonEncode(claims)))
                .replaceAll('=', '');

            final result = await validate('$header.$changed.$signature');

            expect(result.isValid, isFalse);
            expect(result.isSignatureValid, isFalse);
            expect(result.error, contains(_integrityFailure));
          },
        );

        test(
          'validateHolderToken refuses a token another key signed under the holder kid',
          () async {
            final holderToken = await JwtHelper.createAndSignJwt(
              tokenClaims(),
              DidSignerAdapter(holderSigner),
            );
            final forged = await JwtHelper.createAndSignJwt(
              tokenClaims(),
              _KidOverrideSigner(
                DidSignerAdapter(otherSigner),
                _header(holderToken)['kid'] as String,
              ),
            );

            final result = await validate(forged);

            expect(result.isValid, isFalse);
            expect(result.isSignatureValid, isFalse);
            expect(result.error, contains(_integrityFailure));
          },
        );

        test(
          'an issuance assertion another key signed under the holder kid is not valid',
          () async {
            final completer = Completer<AssertionValidationResult?>();
            final proposalId = const Uuid().v4();

            issuer.listenForIncomingMessages(
              onRequestToIssueCredential:
                  ({
                    required message,
                    assertionValidationResult,
                    holderDidFromAssertion,
                    challenge,
                  }) async {
                    completer.complete(assertionValidationResult);
                  },
              onProblemReport: completer.completeError,
            );

            final now = DateTime.timestamp().millisecondsSinceEpoch ~/ 1000;
            final claims = {
              'proposalId': proposalId,
              'iss': holderDidDocument.id,
              'sub': holderDidDocument.id,
              'aud': issuerDidDocument.id,
              'jti': const Uuid().v4(),
              'iat': now,
              'exp': now + 300,
            };
            final holderAssertion = await JwtHelper.createAndSignJwt(
              claims,
              DidSignerAdapter(holderSigner),
            );
            final forgedAssertion = await JwtHelper.createAndSignJwt(
              claims,
              _KidOverrideSigner(
                DidSignerAdapter(otherSigner),
                _header(holderAssertion)['kid'] as String,
              ),
            );

            final message = await createEncryptedMessageForAssertion(
              issuerDidManager: issuerDidManager,
              holderDidManager: holderDidManager,
              signedAssertion: forgedAssertion,
              proposalId: proposalId,
            );
            mockMediator.responseControllers[issuerDidDocument.id]!.add(
              message.toJson(),
            );

            final result = await completer.future;

            expect(result, isNotNull);
            expect(result!.isValid, isFalse);
            expect(result.isSignatureValid, isFalse);
            expect(result.error, contains(_integrityFailure));
          },
        );
      });
    }
  }
}

/// The reason a forged token fails. The issuer reports every error as an
/// invalid signature, so a test that checks only the flags would also pass
/// when the DID does not resolve or the kid names no key.
final _integrityFailure = SsiExceptionType.failedIntegrityVerification.code;

Map<String, dynamic> _header(String jwt) =>
    jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.')[0]))),
        )
        as Map<String, dynamic>;

/// Signs like the wrapped signer, but writes the given kid into the header.
class _KidOverrideSigner implements Signer {
  _KidOverrideSigner(this._inner, this._kid);

  final Signer _inner;
  final String _kid;

  @override
  String get algIanaName => _inner.algIanaName;

  @override
  String? get keyId => _kid;

  @override
  Future<Uint8List> sign(Uint8List input) => _inner.sign(input);
}
