import 'dart:convert';
import 'dart:typed_data';

import 'package:selective_disclosure_jwt/selective_disclosure_jwt.dart';
import 'package:ssi/ssi.dart'
    show DidDocument, SsiException, SsiExceptionType, VerificationMethod;

/// JWT signer for creating, signing and verifying JWTs.

class JwtHelper {
  static final SdJwtHandlerV1 _handler = SdJwtHandlerV1();

  /// Creates a new JWT.
  static Future<String> createAndSignJwt(
    Map<String, dynamic> claims,
    Signer signer,
  ) async {
    final sdJwt = await _handler.sign(
      claims: claims,
      signer: signer,
      disclosureFrame: {},
    );

    return _getJwtStringWithoutDisclosure(sdJwt);
  }

  static String _getJwtStringWithoutDisclosure(SdJwt sdJwt) {
    const separator = '~';
    final serializedSdJwt = sdJwt.serialized;
    if (serializedSdJwt.endsWith(separator)) {
      return serializedSdJwt.substring(0, serializedSdJwt.length - 1);
    }
    return serializedSdJwt;
  }

  /// Decodes a JWT and verifies its signature with a key of the holder.
  ///
  /// The key is the verification method listed under `authentication` or
  /// `assertionMethod` in [holderDidDocument] whose id is the JWT header
  /// `kid`. A JWT without a `kid` is accepted only when every method listed
  /// there carries the same key, so the header never chooses between keys.
  /// The header `alg` must match the type of the key.
  ///
  /// Returns the decoded JWT only when its signature verifies. Throws an
  /// [SsiException] when no key matches, when a JWT without a `kid` meets
  /// a holder with more than one key, when `alg` does not match the key, or
  /// when the signature does not verify. A JWT or a holder key that cannot
  /// be parsed throws too.
  static SdJwt decodeAndVerify({
    required String serializedJwt,
    required DidDocument holderDidDocument,
  }) {
    final header = _decodeHeader(serializedJwt);
    final alg = header['alg'];
    final kid = header['kid'];

    if (alg is! String) {
      throw _verificationError(
        'The JWT header has no alg',
        SsiExceptionType.unsupportedSignatureScheme,
      );
    }
    if (kid != null && kid is! String) {
      throw _verificationError(
        'The JWT header kid is not a string',
        SsiExceptionType.verificationMethodNotFound,
      );
    }

    final verifier = _holderKeyVerifier(holderDidDocument, kid as String?, alg);

    final decodedToken = _handler.decodeAndVerify(
      /// TODO (KS): update sd-jwt to support JWT wout disclosures
      sdJwtToken: '$serializedJwt~',
      verifier: verifier,
    );

    if (decodedToken.isVerified != true) {
      throw _verificationError(
        'The JWT signature does not verify',
        SsiExceptionType.failedIntegrityVerification,
      );
    }

    return decodedToken;
  }

  /// Decodes JWT
  static SdJwt decode({required String serializedJwt}) {
    return SdJwtHandlerV1().unverifiedDecode(sdJwtToken: '$serializedJwt~');
  }

  static Map<String, dynamic> _decodeHeader(String serializedJwt) {
    final parts = serializedJwt.split('~').first.split('.');
    if (parts.length != 3) {
      throw _verificationError(
        'The JWT is malformed',
        SsiExceptionType.failedIntegrityVerification,
      );
    }

    final Object? header;
    try {
      header = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts.first))),
      );
    } on FormatException {
      throw _verificationError(
        'The JWT header is malformed',
        SsiExceptionType.failedIntegrityVerification,
      );
    }

    if (header is! Map<String, dynamic>) {
      throw _verificationError(
        'The JWT header is malformed',
        SsiExceptionType.failedIntegrityVerification,
      );
    }
    return header;
  }

  static _HolderKeyVerifier _holderKeyVerifier(
    DidDocument holderDidDocument,
    String? kid,
    String alg,
  ) {
    final did = holderDidDocument.id;
    final methods = <String, VerificationMethod>{
      for (final method in [
        ...holderDidDocument.authentication,
        ...holderDidDocument.assertionMethod,
      ])
        _absoluteId(did, method.id): method,
    };

    final _HolderKeyVerifier verifier;
    if (kid != null) {
      final method = methods[_absoluteId(did, kid)];
      if (method == null) {
        throw _verificationError(
          'No holder key matches the JWT kid',
          SsiExceptionType.verificationMethodNotFound,
        );
      }
      verifier = _HolderKeyVerifier.forMethod(method);
    } else {
      // Without a kid, nothing in the header may choose the key, so the
      // holder must have exactly one. A did:peer document can list one key
      // under several ids, so count keys, not ids. A key that cannot be read
      // throws here rather than being left out of the count.
      final keys = <String, _HolderKeyVerifier>{};
      for (final method in methods.values) {
        final key = _HolderKeyVerifier.forMethod(method);
        keys[key.publicKey] = key;
      }
      if (keys.length != 1) {
        throw _verificationError(
          'The JWT has no kid, and the holder does not have exactly one key',
          SsiExceptionType.verificationMethodNotFound,
        );
      }
      verifier = keys.values.single;
    }

    if (!verifier.isAllowedAlgorithm(alg)) {
      throw _verificationError(
        'The JWT alg does not match the holder key',
        SsiExceptionType.unsupportedSignatureScheme,
      );
    }
    return verifier;
  }

  static String _absoluteId(String did, String id) =>
      id.startsWith('#') ? '$did$id' : id;
}

/// Verifies signatures with one holder key, using only the algorithm that
/// the key's type implies.
class _HolderKeyVerifier implements Verifier {
  _HolderKeyVerifier._(this._verifier, this._algorithmNames, this.publicKey);

  factory _HolderKeyVerifier.forMethod(VerificationMethod method) {
    final Map<String, String> jwk;
    try {
      jwk = Map<String, String>.of(method.asJwk().doc);
    } on Exception {
      throw _verificationError(
        'The holder key cannot be read as a JWK',
        SsiExceptionType.invalidKeyType,
      );
    }

    final (algorithm, algorithmNames) = switch ((jwk['kty'], jwk['crv'])) {
      ('EC', 'P-256') => (SdJwtSignAlgorithm.es256, const {'ES256'}),
      ('EC', 'P-384') => (SdJwtSignAlgorithm.es384, const {'ES384'}),
      ('EC', 'P-521') => (SdJwtSignAlgorithm.es512, const {'ES512'}),
      ('EC', 'secp256k1' || 'P-256K') => (
        SdJwtSignAlgorithm.es256k,
        const {'ES256K'},
      ),
      // ssi signs Ed25519 JWTs with alg Ed25519; RFC 8037 names it EdDSA.
      ('OKP', 'Ed25519') => (
        SdJwtSignAlgorithm.eddsa,
        const {'EdDSA', 'Ed25519'},
      ),
      _ => throw _verificationError(
        'The holder key type is not supported for JWT verification',
        SsiExceptionType.unsupportedSignatureScheme,
      ),
    };

    if (jwk['crv'] == 'P-256K') {
      jwk['crv'] = 'secp256k1';
    }

    return _HolderKeyVerifier._(
      SDKeyVerifier(SdPublicKey(jwk, algorithm)),
      algorithmNames,
      [jwk['kty'], jwk['crv'], jwk['x'], jwk['y'] ?? ''].join(' '),
    );
  }

  final SDKeyVerifier _verifier;
  final Set<String> _algorithmNames;

  /// The public key, the same for two methods that carry the same key.
  final String publicKey;

  @override
  bool isAllowedAlgorithm(String algorithm) =>
      _algorithmNames.contains(algorithm);

  @override
  bool verify(Uint8List data, Uint8List signature) =>
      _verifier.verify(data, signature);
}

SsiException _verificationError(String message, SsiExceptionType type) =>
    SsiException(message: message, code: type.code);
