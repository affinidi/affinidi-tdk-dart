import 'dart:convert';

import 'package:affinidi_tdk_cryptography/affinidi_tdk_cryptography.dart';
import 'package:affinidi_tdk_vault_iota/affinidi_tdk_vault_iota.dart';
import 'package:ssi/ssi.dart';
import 'package:test/test.dart';

Future<(DidSigner, String)> _signer(String alg) async {
  final KeyPair keyPair = switch (alg) {
    'ML-DSA-44' => MlDsa44KeyPair.generate().$1,
    'ML-DSA-65' => MlDsa65KeyPair.generate().$1,
    _ => MlDsa87KeyPair.generate().$1,
  };
  final document = DidKey.generateDocument(keyPair.publicKey);
  return (
    DidSigner(
      did: document.id,
      didKeyId: document.verificationMethod.first.id,
      keyPair: keyPair,
      signatureScheme: SignatureScheme.fromAlg(alg),
    ),
    document.id,
  );
}

Map<String, dynamic> _payload(String clientId, {int exp = 9999999999}) => {
  'nonce': 'n-${DateTime.now().microsecondsSinceEpoch}',
  'state': 'state',
  'client_id': clientId,
  'client_id_scheme': 'did',
  'client_metadata': {'client_name': 'PQ Verifier'},
  'response_uri': 'https://example.com/response',
  'response_type': 'vp_token',
  'response_mode': 'direct_post',
  'scope': 'openid',
  'exp': exp,
  'iat': 1000000000,
  'presentation_definition': {
    'id': 'pd-1',
    'input_descriptors': <Map<String, dynamic>>[],
  },
};

Future<String> _requestJwt(
  DidSigner signer,
  Map<String, dynamic> payload,
) async {
  final jwt = await JwtUtil(signer).signJwt({
    'alg': signer.signatureScheme.alg,
    'typ': 'JWT',
    'kid': signer.didKeyId,
  }, payload);
  return jwt.serialized;
}

Future<Oid4vpShareRequest> _validate(String jwt) => ShareFlowService(
  cryptography: CryptographyService(),
).validateOid4vpRequest(Uri.parse('openid4vp://authorize?request=$jwt'));

void main() {
  group('request JWT signed with a post-quantum algorithm', () {
    for (final alg in ['ML-DSA-44', 'ML-DSA-65', 'ML-DSA-87']) {
      group(alg, () {
        test('is accepted when it is signed by the client_id key', () async {
          final (signer, did) = await _signer(alg);
          final jwt = await _requestJwt(signer, _payload(did));

          final request = await _validate(jwt);

          expect(request.jwtAssertion, isNotEmpty);
          expect(did, startsWith('did:key:z'));
        });

        test('is rejected when the signature is tampered with', () async {
          final (signer, did) = await _signer(alg);
          final jwt = await _requestJwt(signer, _payload(did));
          final parts = jwt.split('.');
          final signature = base64Url.decode(base64Url.normalize(parts[2]));
          signature[0] ^= 0xff;
          final tampered =
              '${parts[0]}.${parts[1]}.${base64Url.encode(signature).replaceAll('=', '')}';

          await expectLater(_validate(tampered), throwsA(isA<TdkException>()));
        });

        test('is rejected when signed by a key other than client_id', () async {
          final (signer, _) = await _signer(alg);
          final (_, victimDid) = await _signer(alg);
          final jwt = await _requestJwt(signer, _payload(victimDid));

          await expectLater(_validate(jwt), throwsA(isA<TdkException>()));
        });

        test('is rejected when expired', () async {
          final (signer, did) = await _signer(alg);
          final jwt = await _requestJwt(signer, _payload(did, exp: 1000000001));

          await expectLater(
            _validate(jwt),
            throwsA(
              isA<TdkException>().having(
                (e) => e.code,
                'code',
                TdkExceptionType.invalidOrExpiredJwt.code,
              ),
            ),
          );
        });
      });
    }

    test('a level other than the key level is rejected', () async {
      final (signer, did) = await _signer('ML-DSA-65');
      final jwt = await _requestJwt(signer, _payload(did));
      final parts = jwt.split('.');
      final header =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
              )
              as Map<String, dynamic>;
      header['alg'] = 'ML-DSA-44';
      final forged =
          '${base64Url.encode(utf8.encode(jsonEncode(header))).replaceAll('=', '')}.${parts[1]}.${parts[2]}';

      await expectLater(_validate(forged), throwsA(isA<TdkException>()));
    });

    test('an HS256 header cannot select a different verifier', () async {
      final (signer, did) = await _signer('ML-DSA-44');
      final jwt = await _requestJwt(signer, _payload(did));
      final parts = jwt.split('.');
      final header = {'alg': 'HS256', 'typ': 'JWT'};
      final forged =
          '${base64Url.encode(utf8.encode(jsonEncode(header))).replaceAll('=', '')}.${parts[1]}.${parts[2]}';

      await expectLater(_validate(forged), throwsA(isA<TdkException>()));
    });
  });
}
