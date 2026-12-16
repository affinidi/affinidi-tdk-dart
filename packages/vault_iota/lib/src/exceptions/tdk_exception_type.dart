/// Types of exceptions that can occur in the Vault Iota share flow.
enum TdkExceptionType {
  /// Exception thrown when the verifier's client metadata could not be fetched
  /// or parsed.
  failedToFetchVerifierMetadata('failed_to_fetch_verifier_metadata'),

  /// Exception thrown when an empty `clientId` is passed to the verifier
  /// metadata service.
  invalidClientId('invalid_client_id'),

  /// Exception thrown when the JWT in the request URI is invalid or has expired.
  invalidOrExpiredJwt('invalid_or_expired_jwt'),

  /// Exception thrown when the `response_mode` in the request is not `direct_post`.
  invalidResponseMode('invalid_response_mode'),

  /// Exception thrown when the `response_type` in the request is not `vp_token`.
  invalidResponseType('invalid_response_type'),

  /// Exception thrown when `response_uri` is malformed, not HTTPS, or
  /// contains an IP address or invalid hostname.
  invalidResponseUri('invalid_response_uri'),

  /// Exception thrown when the `response_uri` or `redirect_uri` host is not
  /// present in the caller-supplied `trustedVerifiersList`.
  untrustedResponseUri('untrusted_response_uri'),

  /// Exception thrown when the `client_id` field is missing from the request.
  missingClientId('missing_client_id'),

  /// Exception thrown when the `client_id_scheme` in the request is not `did`.
  invalidClientIdScheme('invalid_client_id_scheme'),

  /// Exception thrown when the JWT `aud` claim does not match the wallet DID.
  invalidAudience('invalid_audience'),

  /// Exception thrown when the URI could not be parsed or a required field was missing.
  parseFailure('parse_failure'),

  /// Thrown when a Presentation Definition is structurally invalid.
  invalidPresentationDefinition('invalid_presentation_definition'),

  /// Thrown when a DCQL query is structurally invalid — e.g. a required
  /// field is missing or has the wrong type.
  invalidDcqlQuery('invalid_dcql_query'),

  /// Thrown when a single IDV input descriptor requests more than two VC
  /// types (i.e. more than `VerifiedIdentityDocument` + one specific subtype).
  unsupportedMultipleIdvTypes('unsupported_multiple_idv_types'),

  /// Thrown when submitting the VP to the verifier callback fails — e.g.
  /// network error, invalid state token, or a non-2xx response.
  submissionFailed('submission_failed'),

  /// Thrown when `VpBuilder.build` is called with an empty credentials list.
  emptyCredentials('empty_credentials'),

  /// Thrown when `VpBuilder.build` receives a credential whose format is not
  /// JSON-LD (e.g. JWT-VC or SD-JWT-VC). The LD VP builder can only embed
  /// JSON-LD credentials.
  unsupportedCredentialFormat('unsupported_credential_format'),

  /// Thrown when `IotaShareResponseService` is constructed with an empty
  /// `trustedVerifiersList`.
  emptyTrustedVerifiersList('empty_trusted_verifiers_list'),

  /// Thrown when persisting a consent record to the consumer-provided
  /// `ConsentStorage` fails.
  failedToPersistConsentRecord('failed_to_persist_consent_record'),

  /// Thrown when reading a consent record from the consumer-provided
  /// `ConsentStorage` fails.
  failedToReadConsentRecord('failed_to_read_consent_record'),

  /// Thrown when deleting a consent record from the consumer-provided
  /// `ConsentStorage` fails.
  failedToDeleteConsentRecord('failed_to_delete_consent_record'),

  /// Thrown when the consent record to delete does not exist in the store.
  consentRecordNotFound('consent_record_not_found'),

  /// Thrown when `IotaShareResponseService.submitShareResponse` is called but
  /// the selected credentials do not cover every required DCQL credential query.
  incompleteCredentialSelection('incomplete_credential_selection'),

  /// Thrown when an OID4VP request nonce has already been consumed by a
  /// previous call to `validateOid4vpRequest` within the same session.
  /// Indicates a JWT replay attempt within the token's expiry window.
  replayDetected('replay_detected'),

  /// Thrown when the nonce replay store cannot record a fresh request nonce
  /// because it already holds as many unexpired nonces as it allows. The
  /// request is refused, but it is not a replay.
  replayCacheFull('replay_cache_full'),

  /// Thrown when a consent-history backup section is missing or malformed.
  invalidBackupFormat('invalid_backup_format');

  /// Creates a new instance of [TdkExceptionType].
  const TdkExceptionType(this.code);

  /// The error code associated with this exception type.
  final String code;
}
