import 'dart:async';

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart';
import 'package:ssi/ssi.dart';
import 'package:uuid/uuid.dart';

import '../affinidi_tdk_vdip.dart';
import 'base_issuer_url.dart';
import 'handler_error.dart';

/// Implements the VDIP protocol for an issuer, handling feature disclosure queries and credential issuance requests.
class VdipIssuer {
  /// Underlying mediator DIDComm client used to send and receive messages.
  final DidcommMediatorClient mediatorClient;

  /// DID manager for DIDComm operations.
  final DidManager didManager;

  /// Static list of supported feature disclosures supported by this issuer.
  final List<Disclosure> featureDisclosures;

  /// Creates a new [VdipIssuer] with the provided dependencies.
  VdipIssuer({
    required this.didManager,
    required this.mediatorClient,
    required this.featureDisclosures,
  });

  /// Convenience initializer that creates the underlying [DidcommMediatorClient]
  /// prior to constructing the issuer client instance.
  static Future<VdipIssuer> init({
    required DidDocument mediatorDidDocument,
    required DidManager didManager,
    required List<Disclosure> featureDisclosures,
    AuthorizationProvider? authorizationProvider,
    ClientOptions clientOptions = const ClientOptions(),
  }) async => VdipIssuer(
    didManager: didManager,
    featureDisclosures: featureDisclosures,
    mediatorClient: await DidcommMediatorClient.init(
      didManager: didManager,
      mediatorDidDocument: mediatorDidDocument,
      authorizationProvider: authorizationProvider,
      clientOptions: clientOptions,
    ),
  );

  /// Responds to a feature [queryMessage] by computing and sending a
  /// corresponding `disclose` message. Returns the sent message.
  Future<DiscloseMessage> disclose({required QueryMessage queryMessage}) async {
    final holderDid = queryMessage.from;

    if (holderDid == null) {
      throw StateError('Query message is missing holder.');
    }

    final rawBody = queryMessage.body;

    if (rawBody == null) {
      throw StateError('Query message body is missing.');
    }

    final queryBody = QueryBody.fromJson(Map<String, dynamic>.from(rawBody));

    final message = DiscloseMessage(
      id: const Uuid().v4(),
      to: [holderDid],
      threadId: queryMessage.threadId ?? queryMessage.id,
      body: DiscloseBody(
        disclosures: FeatureDiscoveryHelper.getSupportedFeatures(
          featureDisclosures,
          queryBody.queries,
        ),
      ),
    );

    await mediatorClient.packAndSendMessage(message);
    return message;
  }

  /// Sends an issued credential to the given [holderDid].
  Future<VdipIssuedCredentialMessage> sendIssuedCredentials({
    required String holderDid,
    required VerifiableCredential verifiableCredential,
    String? comment,
    List<Attachment>? attachments,
  }) async {
    VdipIssuedCredentialBody issuedCredentialBody;

    switch (verifiableCredential) {
      case JwtVcDataModelV1():
        issuedCredentialBody = VdipIssuedCredentialBody.jwtVc(
          credential: verifiableCredential.jws,
          comment: comment,
        );
        break;

      case SdJwtDataModelV2():
        issuedCredentialBody = VdipIssuedCredentialBody.sdJwtVc(
          credential: verifiableCredential.sdJwt,
          comment: comment,
        );
        break;

      case VcDataModelV1():
        issuedCredentialBody = VdipIssuedCredentialBody.w3cV1(
          credential: verifiableCredential,
          comment: comment,
        );
        break;

      case VcDataModelV2():
        issuedCredentialBody = VdipIssuedCredentialBody.w3cV2(
          credential: verifiableCredential,
          comment: comment,
        );
        break;

      default:
        throw ArgumentError('Unsupported credential format');
    }

    final message = VdipIssuedCredentialMessage(
      id: const Uuid().v4(),
      to: [holderDid],
      body: issuedCredentialBody.toJson(),
      attachments: attachments,
    );

    await mediatorClient.packAndSendMessage(message);
    return message;
  }

  /// Listens for incoming VDIP issuer-related messages.
  ///
  /// Invokes [onRequestToIssueCredential] when a credential issuance request
  /// arrives, optionally passing assertion validation details. A request
  /// that names a holder but carries no assertion arrives with an
  /// [AssertionValidationResult] whose `isValid` is false, so it can be
  /// answered with a problem report like any other invalid assertion.
  /// Returns the active subscription.
  ///
  /// Callbacks may be `async`; each one is awaited. An error while handling
  /// a message, whether in the message itself or thrown by a callback before
  /// or after an `await`, goes to [onError], which may take the error alone or
  /// the error and its stack trace. The listener keeps running. Without
  /// [onError], a message that cannot be handled is dropped and logged with
  /// `dart:developer`, and an error thrown by a callback is reported to the
  /// current zone as uncaught. [cancelOnError] applies to errors from the
  /// mediator connection only: an error handling one message never cancels
  /// the subscription.
  StreamSubscription listenForIncomingMessages({
    FutureOr<void> Function(QueryMessage)? onFeatureQuery,
    required FutureOr<void> Function({
      required PlainTextMessage message,
      String? challenge,
      AssertionValidationResult? assertionValidationResult,
      String? holderDidFromAssertion,
    })
    onRequestToIssueCredential,
    FutureOr<void> Function(ProblemReportMessage)? onProblemReport,
    Function? onError,
    void Function({int? closeCode, String? closeReason})? onDone,
    bool? cancelOnError,
  }) {
    return mediatorClient.listenForIncomingMessages(
      (message) async {
        try {
          final unpacked = await DidcommMessage.unpackToPlainTextMessage(
            message: message,
            recipientDidManager: didManager,
            expectedMessageWrappingTypes: [
              MessageWrappingType.authcryptPlaintext,
              MessageWrappingType.anoncryptSignPlaintext,
              MessageWrappingType.authcryptSignPlaintext,
              MessageWrappingType.anoncryptAuthcryptPlaintext,
            ],
          );

          final plainTextJson = unpacked.toJson();

          if (onFeatureQuery != null &&
              unpacked.type == QueryMessage.messageType) {
            final query = QueryMessage.fromJson(plainTextJson);
            await runCallback(() => onFeatureQuery(query));

            return;
          }

          // Add fields to callback, assertion validity
          if (unpacked.type == VdipRequestIssuanceMessage.messageType) {
            final plainTextMessage = PlainTextMessage.fromJson(plainTextJson);

            final requestIssuanceMessageBody =
                VdipRequestIssuanceMessageBody.fromJson(plainTextMessage.body!);

            final challenge = requestIssuanceMessageBody.challenge;

            final isRequestForSpecificHolder =
                requestIssuanceMessageBody.holderDid != null;

            if (isRequestForSpecificHolder) {
              final assertion = requestIssuanceMessageBody.assertion;
              final holderDid = requestIssuanceMessageBody.holderDid!;

              final AssertionValidationResult assertionValidationResult;
              if (assertion == null) {
                assertionValidationResult = _missingAssertion;
              } else {
                final vcIssuerDidDocument = await didManager.getDidDocument();
                assertionValidationResult = await _isAssertionValid(
                  jwsAssertion: assertion,
                  holderDid: holderDid,
                  proposalId: requestIssuanceMessageBody.proposalId,
                  vcIssuerDid: vcIssuerDidDocument.id,
                );
              }

              await runCallback(
                () => onRequestToIssueCredential(
                  holderDidFromAssertion: holderDid,
                  assertionValidationResult: assertionValidationResult,
                  message: plainTextMessage,
                  challenge: challenge,
                ),
              );
              return;
            }

            await runCallback(
              () => onRequestToIssueCredential(
                message: plainTextMessage,
                challenge: challenge,
              ),
            );

            return;
          }

          if (onProblemReport != null &&
              unpacked.type == ProblemReportMessage.messageType) {
            final problemReport = ProblemReportMessage.fromJson(plainTextJson);
            await runCallback(() => onProblemReport(problemReport));

            return;
          }
        } catch (error, stackTrace) {
          reportHandlerError(onError, error, stackTrace);
        }
      },
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  /// The result for a request that names a holder but carries no assertion.
  static const _missingAssertion = AssertionValidationResult(
    isValid: false,
    isSignatureValid: false,
    isIssuerValid: false,
    isSubjectValid: false,
    isProposalValid: false,
    isAudienceValid: false,
    isExpirationValid: false,
    error: 'The request names a holder but carries no assertion.',
  );

  /// Validates that the signed JWS [jwsAssertion] subject matches [holderDid].
  Future<AssertionValidationResult> _isAssertionValid({
    required String jwsAssertion,
    required String holderDid,
    required String proposalId,
    required String vcIssuerDid,
  }) async {
    try {
      final resolvedHolderDidDocument = await UniversalDIDResolver
          .defaultResolver
          .resolveDid(holderDid);
      final decodedJwsAssertion = JwtHelper.decodeAndVerify(
        serializedJwt: jwsAssertion,
        holderDidDocument: resolvedHolderDidDocument,
      );

      final payload = decodedJwsAssertion.payload;

      // decodeAndVerify throws unless the signature verifies. Read the
      // result again so a change there cannot turn into a silent pass here.
      final isSignatureValid = decodedJwsAssertion.isVerified == true;

      final assertionProposalId = payload['proposalId'];
      final assertionSubject = payload['sub'];
      final assertionIssuer = payload['iss'];
      final assertionAudienceId = payload['aud'];
      final assertionExpiration = payload['exp'] as int?;

      final isIssuerValid = assertionIssuer == holderDid;
      final isSubjectValid = assertionSubject == holderDid;
      final isProposalValid = assertionProposalId == proposalId;
      final isAudienceValid = assertionAudienceId == vcIssuerDid;
      final isExpirationValid =
          assertionExpiration != null &&
          assertionExpiration > DateTime.now().millisecondsSinceEpoch ~/ 1000;

      final isValid =
          isSignatureValid &&
          isIssuerValid &&
          isSubjectValid &&
          isProposalValid &&
          isAudienceValid &&
          isExpirationValid;

      return AssertionValidationResult(
        isValid: isValid,
        isSignatureValid: isSignatureValid,
        isIssuerValid: isIssuerValid,
        isSubjectValid: isSubjectValid,
        isProposalValid: isProposalValid,
        isAudienceValid: isAudienceValid,
        isExpirationValid: isExpirationValid,
      );
    } catch (e) {
      return AssertionValidationResult(
        isValid: false,
        isSignatureValid: false,
        isIssuerValid: false,
        isSubjectValid: false,
        isProposalValid: false,
        isAudienceValid: false,
        isExpirationValid: false,
        error: e.toString(),
      );
    }
  }

  /// Sends a switch context message to the given [holderDid].
  ///
  /// Throws an [ArgumentError] unless [baseIssuerUrl] is an https URL, or
  /// http on localhost, with no user info, query, fragment, backslash or
  /// whitespace. Holders built on this toolkit refuse any other URL.
  Future<VdipSwitchContextMessage> sendSwitchContext({
    required String holderDid,
    required Uri baseIssuerUrl,
    required String nonce,
    required String threadId,
    List<Attachment>? attachments,
  }) async {
    final checkedUrl = parseBaseIssuerUrl(baseIssuerUrl.toString());
    if (checkedUrl == null) {
      throw ArgumentError.value(
        baseIssuerUrl,
        'baseIssuerUrl',
        'Must be $baseIssuerUrlRule',
      );
    }

    final message = VdipSwitchContextMessage(
      id: const Uuid().v4(),
      to: [holderDid],
      threadId: threadId,
      body: VdipSwitchContextBody(
        baseIssuerUrl: checkedUrl.toString(),
        nonce: nonce,
      ).toJson(),
      attachments: attachments,
    );

    await mediatorClient.packAndSendMessage(message);
    return message;
  }

  /// Validates a token created by the holder during browser context switch.
  ///
  /// Verifies that the JWT token signed by the holder contains the expected
  /// nonce and thread ID, and that it has not expired. The token signature
  /// is verified using the holder's DID document.
  ///
  /// Returns a [TokenValidationResult] with detailed validation information.
  Future<TokenValidationResult> validateHolderToken({
    required String token,
    required String holderDid,
    required String expectedNonce,
    required String expectedThreadId,
  }) async {
    try {
      final resolvedHolderDidDocument = await UniversalDIDResolver
          .defaultResolver
          .resolveDid(holderDid);

      final decodedToken = JwtHelper.decodeAndVerify(
        serializedJwt: token,
        holderDidDocument: resolvedHolderDidDocument,
      );

      final tokenPayload = decodedToken.payload;

      // decodeAndVerify throws unless the signature verifies. Read the
      // result again so a change there cannot turn into a silent pass here.
      final isSignatureValid = decodedToken.isVerified == true;

      final tokenNonce = tokenPayload['nonce'] as String;
      final tokenThreadId = tokenPayload['threadId'] as String;
      final tokenSubject = tokenPayload['sub'] as String;
      final tokenIssuer = tokenPayload['iss'] as String;
      final tokenExpiration = tokenPayload['exp'] as int;

      final isIssuerValid = tokenIssuer == holderDid;
      final isSubjectValid = tokenSubject == holderDid;
      final isNonceValid = tokenNonce == expectedNonce;
      final isThreadIdValid = tokenThreadId == expectedThreadId;
      final isExpirationValid =
          tokenExpiration > DateTime.now().millisecondsSinceEpoch ~/ 1000;

      final isValid =
          isSignatureValid &&
          isIssuerValid &&
          isSubjectValid &&
          isNonceValid &&
          isThreadIdValid &&
          isExpirationValid;

      return TokenValidationResult(
        isValid: isValid,
        isSignatureValid: isSignatureValid,
        isIssuerValid: isIssuerValid,
        isSubjectValid: isSubjectValid,
        isNonceValid: isNonceValid,
        isThreadIdValid: isThreadIdValid,
        isExpirationValid: isExpirationValid,
        nonce: tokenNonce,
      );
    } catch (e) {
      return TokenValidationResult(
        isValid: false,
        isSignatureValid: false,
        isIssuerValid: false,
        isSubjectValid: false,
        isNonceValid: false,
        isThreadIdValid: false,
        isExpirationValid: false,
        nonce: '',
        error: e.toString(),
      );
    }
  }
}
