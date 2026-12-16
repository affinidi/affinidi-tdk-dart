import 'dart:convert';
import 'dart:typed_data';

import 'package:affinidi_tdk_didcomm_mediator_client/src/common/did_signer_adapter.dart';
import 'package:affinidi_tdk_didcomm_mediator_client/src/common/jwt_helper.dart';
import 'package:selective_disclosure_jwt/selective_disclosure_jwt.dart'
    show Signer;
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';

void main() {
  group('JwtHelper', () {
    final testCases = [
      {
        'name': 'P-256',
        'keyType': KeyType.p256,
        'signatureScheme': SignatureScheme.ecdsa_p256_sha256,
        'expectedAlg': 'ES256',
        'allowedAlgs': {'ES256'},
      },
      {
        'name': 'P-384',
        'keyType': KeyType.p384,
        'signatureScheme': SignatureScheme.ecdsa_p384_sha384,
        'expectedAlg': 'ES384',
        'allowedAlgs': {'ES384'},
      },
      {
        'name': 'Ed25519',
        'keyType': KeyType.ed25519,
        'signatureScheme': SignatureScheme.ed25519,
        'expectedAlg': 'Ed25519',
        // ssi writes Ed25519; RFC 8037 names it EdDSA.
        'allowedAlgs': {'Ed25519', 'EdDSA'},
      },
      {
        'name': 'P-521',
        'keyType': KeyType.p521,
        'signatureScheme': SignatureScheme.ecdsa_p521_sha512,
        'expectedAlg': 'ES512',
        'allowedAlgs': {'ES512'},
      },
      {
        'name': 'secp256k1',
        'keyType': KeyType.secp256k1,
        'signatureScheme': SignatureScheme.ecdsa_secp256k1_sha256,
        'expectedAlg': 'ES256K',
        'allowedAlgs': {'ES256K'},
      },
    ];

    for (final testCase in testCases) {
      group('with ${testCase['name']} curve', () {
        late DidSigner signer;
        late DidSignerAdapter signerAdapter;
        late DidKeyManager didManager;

        setUp(() async {
          final keyStore = InMemoryKeyStore();
          final wallet = PersistentWallet(keyStore);
          final keyPair = await wallet.generateKey(
            keyType: testCase['keyType'] as KeyType,
          );

          didManager = DidKeyManager(wallet: wallet, store: InMemoryDidStore());

          await didManager.addVerificationMethod(keyPair.id);

          signer = await didManager.getSigner(
            didManager.assertionMethod.first,
            signatureScheme: testCase['signatureScheme'] as SignatureScheme,
          );

          signerAdapter = DidSignerAdapter(signer);
        });

        test('should strip disclosure part from SD-JWT', () async {
          final claims = {'sub': 'test-subject', 'selective_data': 'sensitive'};

          final result = await JwtHelper.createAndSignJwt(
            claims,
            signerAdapter,
          );

          expect(result.contains('~'), isFalse);

          // Should be a standard JWT format
          final parts = result.split('.');
          expect(parts.length, equals(3));
        });

        test('should verify JWT payload matches input claims', () async {
          final claims = {
            'sub': 'did:example:123',
            'iss': 'https://issuer.example.com',
            'aud': 'https://verifier.example.com',
            'custom_claim': 'custom_value',
          };

          final result = await JwtHelper.createAndSignJwt(
            claims,
            signerAdapter,
          );

          final parts = result.split('.');
          final payloadJson = utf8.decode(
            base64Url.decode(base64Url.normalize(parts[1])),
          );
          final payload = json.decode(payloadJson) as Map<String, dynamic>;

          expect(payload['sub'], equals(claims['sub']));
          expect(payload['iss'], equals(claims['iss']));
          expect(payload['aud'], equals(claims['aud']));
          expect(payload['custom_claim'], equals(claims['custom_claim']));
        });

        test('should use correct algorithm in JWT header', () async {
          final claims = {'sub': 'test-subject'};

          final result = await JwtHelper.createAndSignJwt(
            claims,
            signerAdapter,
          );

          final parts = result.split('.');
          final headerJson = utf8.decode(
            base64Url.decode(base64Url.normalize(parts[0])),
          );
          final header = json.decode(headerJson) as Map<String, dynamic>;

          expect(header['alg'], equals(testCase['expectedAlg']));
          expect(header['kid'], isNotNull);
        });

        test(
          'decodeAndVerify accepts a JWT signed by the holder key',
          () async {
            final jwt = await JwtHelper.createAndSignJwt({
              'sub': 'did:example:123',
            }, signerAdapter);

            final decoded = JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: await didManager.getDidDocument(),
            );

            expect(decoded.isVerified, isTrue);
            expect(decoded.payload['sub'], equals('did:example:123'));
          },
        );

        test(
          'decodeAndVerify rejects a payload changed after signing',
          () async {
            final jwt = await JwtHelper.createAndSignJwt({
              'sub': 'did:example:123',
            }, signerAdapter);
            final [header, payload, signature] = jwt.split('.');
            final claims =
                json.decode(
                      utf8.decode(
                        base64Url.decode(base64Url.normalize(payload)),
                      ),
                    )
                    as Map<String, dynamic>;
            claims['sub'] = 'did:example:456';
            final changed = base64Url
                .encode(utf8.encode(json.encode(claims)))
                .replaceAll('=', '');
            final holderDocument = await didManager.getDidDocument();

            expect(
              () => JwtHelper.decodeAndVerify(
                serializedJwt: '$header.$changed.$signature',
                holderDidDocument: holderDocument,
              ),
              throwsA(_ssiError(SsiExceptionType.failedIntegrityVerification)),
            );
          },
        );

        test('decodeAndVerify rejects a JWT signed by another key', () async {
          final otherWallet = PersistentWallet(InMemoryKeyStore());
          final otherKey = await otherWallet.generateKey(
            keyType: testCase['keyType'] as KeyType,
          );
          final otherManager = DidKeyManager(
            wallet: otherWallet,
            store: InMemoryDidStore(),
          );
          await otherManager.addVerificationMethod(otherKey.id);
          final otherSigner = await otherManager.getSigner(
            otherManager.assertionMethod.first,
            signatureScheme: testCase['signatureScheme'] as SignatureScheme,
          );
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': 'did:example:123',
          }, DidSignerAdapter(otherSigner));
          final holderDocument = await didManager.getDidDocument();

          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: holderDocument,
            ),
            throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
          );

          // The same JWT, presented under the holder's own kid.
          final holderJwt = await JwtHelper.createAndSignJwt({
            'sub': 'did:example:123',
          }, signerAdapter);
          final header = _header(jwt)..['kid'] = _header(holderJwt)['kid'];

          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: _withHeader(jwt, header),
              holderDidDocument: holderDocument,
            ),
            throwsA(_ssiError(SsiExceptionType.failedIntegrityVerification)),
          );
        });

        test('decodeAndVerify rejects every alg that does not match the key, '
            'none and HS256 included', () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': 'did:example:123',
          }, signerAdapter);
          final holderDocument = await didManager.getDidDocument();
          final allowed = testCase['allowedAlgs'] as Set<String>;

          // The signature is the holder's own, so only the alg check can
          // refuse these.
          for (final alg in _jwtAlgs.difference(allowed)) {
            final header = _header(jwt)..['alg'] = alg;
            expect(
              () => JwtHelper.decodeAndVerify(
                serializedJwt: _withHeader(jwt, header),
                holderDidDocument: holderDocument,
              ),
              throwsA(_ssiError(SsiExceptionType.unsupportedSignatureScheme)),
              reason: alg,
            );
          }
        });

        test('decodeAndVerify accepts each alg name of the key type', () async {
          final holderDocument = await didManager.getDidDocument();

          for (final alg in testCase['allowedAlgs'] as Set<String>) {
            final jwt = await JwtHelper.createAndSignJwt({
              'sub': 'did:example:123',
            }, _HeaderOverrideSigner(signerAdapter, alg: alg));

            expect(_header(jwt)['alg'], equals(alg));
            expect(
              JwtHelper.decodeAndVerify(
                serializedJwt: jwt,
                holderDidDocument: holderDocument,
              ).isVerified,
              isTrue,
              reason: alg,
            );
          }
        });

        test('decodeAndVerify accepts a kid relative to the DID', () async {
          final fragment = signer.keyId.substring(signer.keyId.indexOf('#'));
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': 'did:example:123',
          }, _HeaderOverrideSigner(signerAdapter, kid: fragment));

          expect(_header(jwt)['kid'], equals(fragment));
          expect(
            JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: await didManager.getDidDocument(),
            ).isVerified,
            isTrue,
          );
        });

        test(
          'decodeAndVerify accepts no kid when the holder has one key',
          () async {
            final jwt = await JwtHelper.createAndSignJwt({
              'sub': 'did:example:123',
            }, _NoKidSigner(signerAdapter));

            expect(_header(jwt).containsKey('kid'), isFalse);
            expect(
              JwtHelper.decodeAndVerify(
                serializedJwt: jwt,
                holderDidDocument: await didManager.getDidDocument(),
              ).isVerified,
              isTrue,
            );
          },
        );

        test('decodeAndVerify rejects no kid with an alg that does not match '
            'the key, none and HS256 included', () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': 'did:example:123',
          }, _NoKidSigner(signerAdapter));
          final holderDocument = await didManager.getDidDocument();
          final allowed = testCase['allowedAlgs'] as Set<String>;

          for (final alg in _jwtAlgs.difference(allowed)) {
            final header = _header(jwt)..['alg'] = alg;
            expect(
              () => JwtHelper.decodeAndVerify(
                serializedJwt: _withHeader(jwt, header),
                holderDidDocument: holderDocument,
              ),
              throwsA(_ssiError(SsiExceptionType.unsupportedSignatureScheme)),
              reason: alg,
            );
          }
        });

        test(
          'decodeAndVerify rejects a kid that is not a key of the holder',
          () async {
            final jwt = await JwtHelper.createAndSignJwt({
              'sub': 'did:example:123',
            }, signerAdapter);
            final header = _header(jwt);
            final fragment = (header['kid'] as String).split('#').last;
            header['kid'] = 'did:example:another#$fragment';
            final holderDocument = await didManager.getDidDocument();

            expect(
              () => JwtHelper.decodeAndVerify(
                serializedJwt: _withHeader(jwt, header),
                holderDidDocument: holderDocument,
              ),
              throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
            );
          },
        );

        test('should produce valid signature that can be verified', () async {
          final claims = {
            'sub': 'did:example:123',
            'iat': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          };

          final jwt = await JwtHelper.createAndSignJwt(claims, signerAdapter);

          final parts = jwt.split('.');
          expect(parts.length, equals(3));

          expect(
            () => base64Url.decode(base64Url.normalize(parts[0])),
            returnsNormally,
          );
          expect(
            () => base64Url.decode(base64Url.normalize(parts[1])),
            returnsNormally,
          );
          expect(
            () => base64Url.decode(base64Url.normalize(parts[2])),
            returnsNormally,
          );

          final signature = base64Url.decode(base64Url.normalize(parts[2]));
          expect(signature, isNotEmpty);
        });
      });
    }

    group('with a holder that has two keys', () {
      const holderDid = 'did:example:holder';
      late DidSigner firstSigner;
      late DidSigner secondSigner;
      late DidSigner thirdSigner;

      // A P-256 key and an Ed25519 key, listed with relative ids, as did:peer
      // and did:web documents often do.
      late DidDocument twoKeyDocument;
      // Two P-256 keys.
      late DidDocument twoSameTypeKeysDocument;

      setUp(() async {
        final wallet = PersistentWallet(InMemoryKeyStore());
        final p256 = await wallet.generateKey(keyType: KeyType.p256);
        final ed25519 = await wallet.generateKey(keyType: KeyType.ed25519);
        final otherP256 = await wallet.generateKey(keyType: KeyType.p256);

        Future<Map<String, dynamic>> jwkOf(String keyId) async {
          final publicKey = await wallet.getPublicKey(keyId);
          final document = DidKey.generateDocument(publicKey);
          return Map<String, dynamic>.from(
            document.verificationMethod.first.asJwk().toJson(),
          );
        }

        Map<String, dynamic> method(String id, Map<String, dynamic> jwk) => {
          'id': id,
          'type': 'JsonWebKey2020',
          'controller': holderDid,
          'publicKeyJwk': jwk,
        };

        twoKeyDocument = DidDocument.fromJson({
          '@context': ['https://www.w3.org/ns/did/v1'],
          'id': holderDid,
          'verificationMethod': [
            method('#key-1', await jwkOf(p256.id)),
            method('#key-2', await jwkOf(ed25519.id)),
          ],
          'authentication': ['#key-1', '#key-2'],
          'assertionMethod': ['#key-1', '#key-2'],
        });

        twoSameTypeKeysDocument = DidDocument.fromJson({
          '@context': ['https://www.w3.org/ns/did/v1'],
          'id': holderDid,
          'verificationMethod': [
            method('#key-1', await jwkOf(p256.id)),
            method('#key-3', await jwkOf(otherP256.id)),
          ],
          'authentication': ['#key-1', '#key-3'],
          'assertionMethod': ['#key-1', '#key-3'],
        });

        firstSigner = DidSigner(
          did: holderDid,
          didKeyId: '$holderDid#key-1',
          keyPair: await wallet.getKeyPair(p256.id),
          signatureScheme: SignatureScheme.ecdsa_p256_sha256,
        );
        secondSigner = DidSigner(
          did: holderDid,
          didKeyId: '$holderDid#key-2',
          keyPair: await wallet.getKeyPair(ed25519.id),
          signatureScheme: SignatureScheme.ed25519,
        );
        thirdSigner = DidSigner(
          did: holderDid,
          didKeyId: '$holderDid#key-3',
          keyPair: await wallet.getKeyPair(otherP256.id),
          signatureScheme: SignatureScheme.ecdsa_p256_sha256,
        );
      });

      test(
        'decodeAndVerify uses the key the kid names, not the first key',
        () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, DidSignerAdapter(secondSigner));

          final decoded = JwtHelper.decodeAndVerify(
            serializedJwt: jwt,
            holderDidDocument: twoKeyDocument,
          );

          expect(decoded.isVerified, isTrue);
        },
      );

      test(
        'decodeAndVerify rejects a kid pointing at a key that did not sign',
        () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, DidSignerAdapter(thirdSigner));
          final header = _header(jwt)..['kid'] = '$holderDid#key-1';

          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: _withHeader(jwt, header),
              holderDidDocument: twoSameTypeKeysDocument,
            ),
            throwsA(_ssiError(SsiExceptionType.failedIntegrityVerification)),
          );
        },
      );

      test('decodeAndVerify rejects no kid when the holder has two keys, '
          'even of different types', () async {
        for (final signer in [firstSigner, secondSigner]) {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, _NoKidSigner(DidSignerAdapter(signer)));

          expect(_header(jwt).containsKey('kid'), isFalse);
          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: twoKeyDocument,
            ),
            throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
            reason: signer.keyId,
          );
        }
      });

      test(
        'decodeAndVerify accepts no kid when one key is listed under two ids',
        () async {
          // As a did:peer document lists one key for authentication and
          // again for assertionMethod.
          final jwk = twoKeyDocument.verificationMethod.first.asJwk().toJson();
          final oneKeyDocument = DidDocument.fromJson({
            '@context': ['https://www.w3.org/ns/did/v1'],
            'id': holderDid,
            'verificationMethod': [
              _method(holderDid, '#key-1', jwk),
              _method(holderDid, '#key-5', jwk),
            ],
            'authentication': ['#key-1'],
            'assertionMethod': ['#key-5'],
          });
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, _NoKidSigner(DidSignerAdapter(firstSigner)));

          expect(
            JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: oneKeyDocument,
            ).isVerified,
            isTrue,
          );
        },
      );

      test(
        'decodeAndVerify rejects no kid when two keys fit the alg',
        () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, _NoKidSigner(DidSignerAdapter(firstSigner)));

          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: twoSameTypeKeysDocument,
            ),
            throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
          );
        },
      );
    });

    group('with keys for other purposes', () {
      const holderDid = 'did:example:holder';
      late DidDocument document;
      late DidSigner holderSigner;
      late DidSigner keyAgreementSigner;
      late DidSigner capabilityInvocationSigner;

      setUp(() async {
        final wallet = PersistentWallet(InMemoryKeyStore());
        final holderKey = await wallet.generateKey(keyType: KeyType.p256);
        final agreementKey = await wallet.generateKey(keyType: KeyType.p256);
        final invocationKey = await wallet.generateKey(keyType: KeyType.p256);

        // One holder key, plus a P-256 key listed only under keyAgreement and
        // one listed only under capabilityInvocation.
        document = DidDocument.fromJson({
          '@context': ['https://www.w3.org/ns/did/v1'],
          'id': holderDid,
          'verificationMethod': [
            _method(holderDid, '#key-1', await _jwkOf(wallet, holderKey.id)),
            _method(
              holderDid,
              '#key-agreement',
              await _jwkOf(wallet, agreementKey.id),
            ),
            _method(
              holderDid,
              '#key-invocation',
              await _jwkOf(wallet, invocationKey.id),
            ),
          ],
          'authentication': ['#key-1'],
          'assertionMethod': ['#key-1'],
          'keyAgreement': ['#key-agreement'],
          'capabilityInvocation': ['#key-invocation'],
        });

        Future<DidSigner> signerFor(String keyId, String fragment) async =>
            DidSigner(
              did: holderDid,
              didKeyId: '$holderDid$fragment',
              keyPair: await wallet.getKeyPair(keyId),
              signatureScheme: SignatureScheme.ecdsa_p256_sha256,
            );

        holderSigner = await signerFor(holderKey.id, '#key-1');
        keyAgreementSigner = await signerFor(agreementKey.id, '#key-agreement');
        capabilityInvocationSigner = await signerFor(
          invocationKey.id,
          '#key-invocation',
        );
      });

      test('decodeAndVerify accepts the holder key', () async {
        final jwt = await JwtHelper.createAndSignJwt({
          'sub': holderDid,
        }, DidSignerAdapter(holderSigner));

        expect(
          JwtHelper.decodeAndVerify(
            serializedJwt: jwt,
            holderDidDocument: document,
          ).isVerified,
          isTrue,
        );
      });

      test('decodeAndVerify rejects a kid naming a keyAgreement key', () async {
        final jwt = await JwtHelper.createAndSignJwt({
          'sub': holderDid,
        }, DidSignerAdapter(keyAgreementSigner));

        expect(
          () => JwtHelper.decodeAndVerify(
            serializedJwt: jwt,
            holderDidDocument: document,
          ),
          throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
        );
      });

      test(
        'decodeAndVerify rejects a kid naming a capabilityInvocation key',
        () async {
          final jwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, DidSignerAdapter(capabilityInvocationSigner));

          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: jwt,
              holderDidDocument: document,
            ),
            throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
          );
        },
      );

      test(
        'decodeAndVerify checks no kid against the holder key only',
        () async {
          final holderJwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, _NoKidSigner(DidSignerAdapter(holderSigner)));
          final agreementJwt = await JwtHelper.createAndSignJwt({
            'sub': holderDid,
          }, _NoKidSigner(DidSignerAdapter(keyAgreementSigner)));

          expect(
            JwtHelper.decodeAndVerify(
              serializedJwt: holderJwt,
              holderDidDocument: document,
            ).isVerified,
            isTrue,
          );
          expect(
            () => JwtHelper.decodeAndVerify(
              serializedJwt: agreementJwt,
              holderDidDocument: document,
            ),
            throwsA(_ssiError(SsiExceptionType.failedIntegrityVerification)),
          );
        },
      );

      test('decodeAndVerify rejects a kid that names no key', () async {
        final jwt = await JwtHelper.createAndSignJwt(
          {'sub': holderDid},
          _HeaderOverrideSigner(
            DidSignerAdapter(holderSigner),
            kid: '$holderDid#key-9',
          ),
        );

        expect(
          () => JwtHelper.decodeAndVerify(
            serializedJwt: jwt,
            holderDidDocument: document,
          ),
          throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
        );
      });

      test('decodeAndVerify rejects a header without alg', () async {
        final jwt = await JwtHelper.createAndSignJwt({
          'sub': holderDid,
        }, DidSignerAdapter(holderSigner));
        final header = _header(jwt)..remove('alg');

        expect(
          () => JwtHelper.decodeAndVerify(
            serializedJwt: _withHeader(jwt, header),
            holderDidDocument: document,
          ),
          throwsA(_ssiError(SsiExceptionType.unsupportedSignatureScheme)),
        );
      });

      test('decodeAndVerify rejects a kid that is not a string', () async {
        final jwt = await JwtHelper.createAndSignJwt({
          'sub': holderDid,
        }, DidSignerAdapter(holderSigner));
        final header = _header(jwt)..['kid'] = 1;

        expect(
          () => JwtHelper.decodeAndVerify(
            serializedJwt: _withHeader(jwt, header),
            holderDidDocument: document,
          ),
          throwsA(_ssiError(SsiExceptionType.verificationMethodNotFound)),
        );
      });
    });
  });
}

/// Every alg a JWT header might carry, matching or not.
const _jwtAlgs = {
  'ES256',
  'ES384',
  'ES512',
  'ES256K',
  'EdDSA',
  'Ed25519',
  'none',
  'HS256',
  'RS256',
  'PS256',
};

Future<Map<String, dynamic>> _jwkOf(Wallet wallet, String keyId) async {
  final publicKey = await wallet.getPublicKey(keyId);
  final document = DidKey.generateDocument(publicKey);
  return Map<String, dynamic>.from(
    document.verificationMethod.first.asJwk().toJson(),
  );
}

Map<String, dynamic> _method(
  String controller,
  String id,
  Map<String, dynamic> jwk,
) => {
  'id': id,
  'type': 'JsonWebKey2020',
  'controller': controller,
  'publicKeyJwk': jwk,
};

Matcher _ssiError(SsiExceptionType type) =>
    isA<SsiException>().having((e) => e.code, 'code', type.code);

Map<String, dynamic> _header(String jwt) =>
    json.decode(
          utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.')[0]))),
        )
        as Map<String, dynamic>;

String _withHeader(String jwt, Map<String, dynamic> header) {
  final [_, payload, signature] = jwt.split('.');
  final encoded = base64Url
      .encode(utf8.encode(json.encode(header)))
      .replaceAll('=', '');
  return '$encoded.$payload.$signature';
}

/// Signs like the wrapped signer, but leaves the kid out of the JWT header.
class _NoKidSigner implements Signer {
  _NoKidSigner(this._inner);

  final Signer _inner;

  @override
  String get algIanaName => _inner.algIanaName;

  @override
  String? get keyId => null;

  @override
  Future<Uint8List> sign(Uint8List input) => _inner.sign(input);
}

/// Signs like the wrapped signer, but writes the given alg or kid into the
/// JWT header.
class _HeaderOverrideSigner implements Signer {
  _HeaderOverrideSigner(this._inner, {String? alg, String? kid})
    : _alg = alg,
      _kid = kid;

  final Signer _inner;
  final String? _alg;
  final String? _kid;

  @override
  String get algIanaName => _alg ?? _inner.algIanaName;

  @override
  String? get keyId => _kid ?? _inner.keyId;

  @override
  Future<Uint8List> sign(Uint8List input) => _inner.sign(input);
}
