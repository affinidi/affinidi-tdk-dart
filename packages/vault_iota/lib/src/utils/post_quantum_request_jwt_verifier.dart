import 'dart:convert';
import 'dart:typed_data';

import 'package:affinidi_tdk_cryptography/affinidi_tdk_cryptography.dart';
import 'package:ssi/ssi.dart';

/// Verifies OID4VP request JWTs signed with a post-quantum algorithm
/// (ML-DSA-44, ML-DSA-65 or ML-DSA-87) by a `did:key` verifier.
///
/// The classical secp256k1 request JWT keeps going through
/// [CryptographyServiceInterface.verifyJwt]; this class only handles the
/// algorithms that one cannot.
class PostQuantumRequestJwtVerifier {
  /// The JOSE `alg` values handled here. Anything else is refused, so a header
  /// can never select `none`, a symmetric algorithm or a classical one.
  static const supportedAlgorithms = {'ML-DSA-44', 'ML-DSA-65', 'ML-DSA-87'};

  /// Returns the `alg` of the JWT header of [jwt] when it is one of the
  /// post-quantum algorithms, otherwise `null` (not a JWT, or a classical one).
  static String? postQuantumAlgorithmOf(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      final header = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
      );
      final alg = header is Map<String, dynamic> ? header['alg'] : null;
      return alg is String && supportedAlgorithms.contains(alg) ? alg : null;
    } catch (_) {
      return null;
    }
  }

  /// Verifies [jwt] against the key held by the `did:key` [didKey].
  ///
  /// Never throws; a failure is reported in the result. The expiry is checked
  /// like [CryptographyServiceInterface.verifyJwt] does.
  static Future<VerifyJwtResult> verify({
    required String jwt,
    required String didKey,
  }) async {
    VerifyJwtResult invalid(String message) => VerifyJwtResult(
      isValid: false,
      isExpired: false,
      errorMessage: message,
      jwtPayload: null,
    );

    try {
      final alg = postQuantumAlgorithmOf(jwt);
      if (alg == null) return invalid('Unsupported JWT algorithm');

      final document = DidKey.resolve(didKey);
      final kid = document.verificationMethod.first.id;
      final verifier = await DidVerifier.create(
        algorithm: SignatureScheme.fromAlg(alg),
        issuerDid: didKey,
        kid: kid,
        didResolver: _DidKeyResolver(document),
        relationship: VerificationRelationship.authentication,
      );
      if (!verifier.isAllowedAlgorithm(alg)) {
        return invalid('Key does not allow algorithm $alg');
      }

      final parts = jwt.split('.');
      final signingInput = Uint8List.fromList(
        ascii.encode('${parts[0]}.${parts[1]}'),
      );
      final signature = base64Url.decode(base64Url.normalize(parts[2]));
      if (!verifier.verify(signingInput, signature)) {
        return invalid('Invalid signature');
      }

      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (payload is! Map<String, dynamic>) return invalid('Invalid payload');

      final exp = payload['exp'];
      if (exp is num &&
          exp.toInt() <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
        return VerifyJwtResult(
          isValid: false,
          isExpired: true,
          errorMessage: 'Jwt is expired',
          jwtPayload: null,
        );
      }
      return VerifyJwtResult(
        isValid: true,
        isExpired: false,
        errorMessage: '',
        jwtPayload: payload,
      );
    } catch (e) {
      return invalid('Invalid JWT: $e');
    }
  }
}

class _DidKeyResolver implements DidResolver {
  final DidDocument _document;
  _DidKeyResolver(this._document);

  @override
  Future<DidDocument> resolveDid(String did) async => _document;
}
