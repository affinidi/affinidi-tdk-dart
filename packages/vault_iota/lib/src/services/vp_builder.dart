import 'package:affinidi_tdk_common/affinidi_tdk_common.dart';
import 'package:ssi/ssi.dart';
import 'package:uuid/uuid.dart';

import '../exceptions/tdk_exception_type.dart';
import '../extensions/did_signer_extensions.dart';
import '../models/vp_data_model.dart';

const _dataIntegrityV2ContextUrl =
    'https://w3id.org/security/data-integrity/v2';

/// Defines the contract for building a signed Verifiable Presentation.
abstract class VpBuilderInterface {
  /// Builds a signed VP from the given [signer], [credentials], [nonce],
  /// and [domain]. The data model version is inferred from the credentials.
  ///
  /// Parameters:
  /// * [signer] - The DID signer that controls the holder's key.
  /// * [credentials] - The ordered list of credentials to include in the VP.
  /// * [nonce] - The nonce from the OID4VP request; used as the proof challenge.
  /// * [domain] - The `client_id` from the OID4VP request; binds the VP to the
  ///   verifier.
  ///
  /// Returns a [Future] containing the signed VP as a JSON map.
  /// Throws [TdkException] with [TdkExceptionType.emptyCredentials] if [credentials] is empty.
  /// Throws [UnsupportedError] if the signer uses an unsupported key scheme.
  Future<Map<String, dynamic>> build({
    required DidSigner signer,
    required List<ParsedVerifiableCredential<dynamic>> credentials,
    required String nonce,
    required String domain,
  });
}

/// Builds and signs a W3C Verifiable Presentation (Data Model V1 or V2).
class VpBuilder implements VpBuilderInterface {
  /// Creates a [VpBuilder].
  const VpBuilder();

  @override
  Future<Map<String, dynamic>> build({
    required DidSigner signer,
    required List<ParsedVerifiableCredential<dynamic>> credentials,
    required String nonce,
    required String domain,
  }) async {
    if (credentials.isEmpty) {
      throw TdkException(
        message: 'credentials must not be empty',
        code: TdkExceptionType.emptyCredentials.code,
      );
    }

    // This builder produces a JSON-LD Verifiable Presentation, so every
    // credential must be JSON-LD. Reject JWT-VC / SD-JWT-VC up front with a
    // clear error instead of letting the LD suite fail with an opaque message.
    for (final vc in credentials) {
      if (vc is! LdVcDataModelV1 && vc is! LdVcDataModelV2) {
        throw TdkException(
          message:
              'Unsupported credential format for VP building: ${vc.runtimeType}. '
              'This builder produces JSON-LD presentations and supports only '
              'JSON-LD credentials (LdVcDataModelV1 / LdVcDataModelV2). '
              'JWT-VC and SD-JWT-VC credentials are not supported.',
          code: TdkExceptionType.unsupportedCredentialFormat.code,
        );
      }
    }

    final proofGenerator = signer.toProofGenerator(
      nonce: nonce,
      domain: domain,
    );

    return switch (_resolveDataModel(credentials)) {
      VpDataModel.v1 => _buildV1(
        signer: signer,
        credentials: credentials,
        proofGenerator: proofGenerator,
      ),
      VpDataModel.v2 => _buildV2(
        signer: signer,
        credentials: credentials,
        proofGenerator: proofGenerator,
      ),
    };
  }

  /// Detects the VP data model version from the credentials' JSON-LD contexts.
  ///
  /// Checks every credential — if any contains [dmV2ContextUrl], the VP must
  /// be DM v2. Otherwise defaults to DM v1.
  VpDataModel _resolveDataModel(
    List<ParsedVerifiableCredential<dynamic>> credentials,
  ) {
    final isV2 = credentials.any((vc) {
      final contextRaw = vc.context.toJson();
      final contextList = contextRaw is List ? contextRaw : [contextRaw];
      return contextList.contains(dmV2ContextUrl);
    });
    return isV2 ? VpDataModel.v2 : VpDataModel.v1;
  }

  Future<Map<String, dynamic>> _buildV1({
    required DidSigner signer,
    required List<ParsedVerifiableCredential<dynamic>> credentials,
    required EmbeddedProofGenerator proofGenerator,
  }) async {
    final unsigned = MutableVpDataModelV1(
      context: MutableJsonLdContext.fromJson([
        dmV1ContextUrl,
        // Data Integrity suites need this context on a v1 VP.
        // Secp256k1Signature2019 does not, and its loader has no cached copy.
        if (proofGenerator is! Secp256k1Signature2019Generator)
          _dataIntegrityV2ContextUrl,
      ]),
      id: Uri.parse('urn:uuid:${const Uuid().v4()}'),
      type: {'VerifiablePresentation'},
      holder: MutableHolder.uri(signer.did),
      verifiableCredential: credentials,
    );

    final signed = await LdVpDm1Suite().issue(
      unsignedData: VpDataModelV1.fromMutable(unsigned),
      proofGenerator: proofGenerator,
    );

    return signed.toJson();
  }

  Future<Map<String, dynamic>> _buildV2({
    required DidSigner signer,
    required List<ParsedVerifiableCredential<dynamic>> credentials,
    required EmbeddedProofGenerator proofGenerator,
  }) async {
    final unsigned = MutableVpDataModelV2(
      context: MutableJsonLdContext.fromJson([dmV2ContextUrl]),
      id: Uri.parse('urn:uuid:${const Uuid().v4()}'),
      type: {'VerifiablePresentation'},
      holder: MutableHolder.uri(signer.did),
      verifiableCredential: credentials,
    );

    final signed = await LdVpDm2Suite().issue(
      unsignedData: VpDataModelV2.fromMutable(unsigned),
      proofGenerator: proofGenerator,
    );

    return signed.toJson();
  }
}
