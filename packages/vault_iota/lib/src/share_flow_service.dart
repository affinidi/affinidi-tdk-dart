import 'package:affinidi_tdk_common/affinidi_tdk_common.dart';
import 'package:affinidi_tdk_cryptography/affinidi_tdk_cryptography.dart';

import 'exceptions/tdk_exception_type.dart';
import 'models/iota_payload.dart';
import 'models/share_requirements.dart';
import 'services/nonce_replay_store.dart';
import 'share_flow_service_interface.dart';
import 'utils/nonce_replay_cache.dart';

/// Implementation of [ShareFlowServiceInterface] that parses and validates
/// OID4VP request URIs.
class ShareFlowService implements ShareFlowServiceInterface {
  final CryptographyServiceInterface _cryptography;
  final NonceReplayStore _replayCache;
  final int _maxRequestLifetimeSeconds;

  /// The longest request lifetime (`exp - iat`) accepted by default: ten
  /// minutes, the default lifetime of an Iota request token.
  static const defaultMaxRequestLifetime = Duration(minutes: 10);

  static const _directPost = 'direct_post';
  static const _vpToken = 'vp_token';
  static const _didScheme = 'did';
  // OID4VP JWTs have a short lifetime; 60 s tolerance allows for reasonable
  // clock skew while still rejecting future-dated tokens.
  static const _iatToleranceSeconds = 60;

  /// Throws a [TdkException] with the given [message] and [type] code.
  ///
  /// [originalMessage] is an optional underlying error message to include.
  static Never _throw(
    String message,
    TdkExceptionType type, {
    String? originalMessage,
  }) => throw TdkException(
    message: message,
    code: type.code,
    originalMessage: originalMessage,
  );

  /// Creates a new [ShareFlowService] instance.
  ///
  /// Parameters:
  /// * [replayCache] - optional nonce replay store; defaults to an in-memory
  ///   [NonceReplayCache] scoped to this instance. Inject a persistent
  ///   [NonceReplayStore] implementation for replay protection that survives
  ///   app restarts, or to share state across service instances.
  /// * [maxRequestLifetime] - the longest `exp - iat` a request may have;
  ///   longer-lived requests are refused before their nonce is recorded, so
  ///   every nonce in the replay store expires soon after it is stored.
  ///   Defaults to [defaultMaxRequestLifetime]. Must be positive.
  ShareFlowService({
    required CryptographyServiceInterface cryptography,
    NonceReplayStore? replayCache,
    Duration maxRequestLifetime = defaultMaxRequestLifetime,
  }) : _cryptography = cryptography,
       _replayCache = replayCache ?? NonceReplayCache(),
       _maxRequestLifetimeSeconds = maxRequestLifetime.inSeconds {
    if (_maxRequestLifetimeSeconds <= 0) {
      throw ArgumentError.value(
        maxRequestLifetime.toString(),
        'maxRequestLifetime',
        'must be at least one second',
      );
    }
  }

  @override
  Future<Oid4vpShareRequest> validateOid4vpRequest(
    Uri uri, {
    String? walletDid,
  }) async {
    final embeddedException = uri.queryParameters['exception'];
    if (embeddedException != null) {
      _throw(
        'Request failed.',
        TdkExceptionType.parseFailure,
        originalMessage: embeddedException,
      );
    }

    final jwtToken = uri.queryParameters['request'];
    if (jwtToken == null) {
      _throw(
        'Non-Iota OID4VP URIs are not supported.',
        TdkExceptionType.parseFailure,
      );
    }

    final Map<String, dynamic> decoded;
    try {
      decoded = _cryptography.decodeJwtToken(token: jwtToken);
    } catch (e) {
      _throw(
        'Failed to decode JWT token.',
        TdkExceptionType.parseFailure,
        originalMessage: e.toString(),
      );
    }

    final IotaPayload payload;
    try {
      payload = IotaPayload.fromJson(decoded);
    } catch (e) {
      _throw(
        'JWT payload is missing required fields.',
        TdkExceptionType.parseFailure,
        originalMessage: e.toString(),
      );
    }

    if (payload.clientId.isEmpty) {
      _throw('client_id is required.', TdkExceptionType.missingClientId);
    }

    final verifyResult = _cryptography.verifyJwt(
      jwtToken: jwtToken,
      didKey: payload.clientId,
    );
    if (!verifyResult.isValid) {
      _throw(
        'JWT signature verification failed.',
        TdkExceptionType.invalidOrExpiredJwt,
        originalMessage: verifyResult.errorMessage,
      );
    }
    if (verifyResult.isExpired) {
      _throw(
        'JWT has expired.',
        TdkExceptionType.invalidOrExpiredJwt,
        originalMessage: verifyResult.errorMessage,
      );
    }
    if (payload.clientIdScheme != _didScheme) {
      _throw(
        "client_id_scheme must be '$_didScheme', "
        'got: ${payload.clientIdScheme}.',
        TdkExceptionType.invalidClientIdScheme,
      );
    }
    if (payload.aud != null) {
      if (walletDid == null) {
        _throw(
          'walletDid must be provided when JWT contains aud claim.',
          TdkExceptionType.invalidAudience,
        );
      }
      if (payload.aud != walletDid) {
        _throw(
          'JWT aud does not match the wallet DID.',
          TdkExceptionType.invalidAudience,
        );
      }
    }

    // Reject future-dated tokens (iat > now + tolerance) to prevent issuance
    // of JWTs with a fabricated timestamp that extends their effective lifetime.
    final iatBound =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + _iatToleranceSeconds;
    if (payload.iat > iatBound) {
      _throw('JWT iat is in the future.', TdkExceptionType.invalidOrExpiredJwt);
    }

    // Refuse long-lived requests rather than forget nonces early: with iat
    // bounded above, every nonce recorded below expires within the lifetime
    // limit plus the iat tolerance, so the replay store empties on its own.
    // Compared as a sum, which cannot overflow once iat is bounded above.
    if (payload.exp > payload.iat + _maxRequestLifetimeSeconds) {
      _throw(
        'JWT lifetime (exp - iat) is longer than '
        '$_maxRequestLifetimeSeconds seconds.',
        TdkExceptionType.invalidOrExpiredJwt,
      );
    }

    if (payload.responseMode != _directPost) {
      _throw(
        'Invalid response_mode: ${payload.responseMode}.',
        TdkExceptionType.invalidResponseMode,
      );
    }

    if (payload.responseType != _vpToken) {
      _throw(
        'Invalid response_type: ${payload.responseType}.',
        TdkExceptionType.invalidResponseType,
      );
    }

    final shareRequest = Oid4vpShareRequest.fromPayload(
      payload,
      jwtAssertion: jwtToken,
    );

    // OID4VP §11.2: enforce nonce uniqueness to prevent replay within the
    // JWT exp window. Recorded last, so a request refused for another reason
    // does not hold a place in the replay store until its exp.
    // See: https://openid.net/specs/openid-4-verifiable-presentations-1_0.html#section-11.2
    if (!await _replayCache.record(payload.nonce, payload.exp)) {
      _throw(
        'Request nonce has already been consumed. Possible JWT replay attack.',
        TdkExceptionType.replayDetected,
      );
    }

    return shareRequest;
  }
}
