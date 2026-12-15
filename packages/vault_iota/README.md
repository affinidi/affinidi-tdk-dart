# Affinidi TDK - Vault Iota

The Affinidi TDK - Vault Iota package provides libraries to implement the OID4VP (OpenID for Verifiable Presentations) sharing flow using the Affinidi Iota Framework. It handles the end-to-end presentation exchange, from verifier request ingestion to Verifiable Presentation submission, matching requested credentials against those stored in the user's Vault.

## Key Features

- Parse and validate Iota OID4VP request URIs.
- Classify the verifier's request and extract the requested credentials and purpose metadata.
- Match the requested credentials against credentials stored in the user's Vault.
- Build and submit a signed Verifiable Presentation in response to the verifier's request.
- Manage consent records and support automatic consent for trusted verifiers.
- Storage-agnostic, with no dependency on a specific credential or consent record store.

> **Note:** For the WebSocket data-sharing flow, we recommend authenticating
> the user before starting the flow, so responses are tied to a known holder.

## Requirements

- Dart SDK version ^3.8.0

## Installation

Run:

```bash
dart pub add affinidi_tdk_vault_iota
```

or manually add the package to your `pubspec.yaml` file:

```yaml
dependencies:
  affinidi_tdk_vault_iota: ^<version_number>
```

and then run the command below to install the package:

```bash
dart pub get
```

## Usage

After successfully installing the package, import it into your code.

```dart
import 'package:affinidi_tdk_vault_iota/affinidi_tdk_vault_iota.dart';
```

### Step 1 — Parse the OID4VP request URI

```dart
final service = ShareFlowService(cryptography: myCryptographyService);

final shareRequest = await service.validateOid4vpRequest(
  Uri.parse('openid4vp://authorize?request=<jwt>'),
  walletDid: 'did:key:z6Mk...', // optional — validates the `aud` claim
);

// shareRequest.request exposes the normalised parameters
// (clientId, nonce, acceptResponseUri, state, ...).
```

`validateOid4vpRequest` returns an `Oid4vpShareRequest`. Treat it as an
opaque handle — the package routes between PEX and DCQL internally, so you
pass the same `shareRequest` to the credential-matching and submission
services regardless of which query protocol the verifier used.

### Step 2 — Find matching credentials

Pass the `shareRequest` and the credentials stored in the user's Vault to
`CredentialMatcherService.match()`. The service routes to PEX or DCQL
internally and returns a `MatchedCredentialsResult`.

```dart
final matcher = CredentialMatcherService();

final result = await matcher.match(shareRequest, allVaultCredentials);

if (!result.hasEnoughVCsAvailableToShare) {
  // The Vault does not hold enough credentials to satisfy the request.
  return;
}

// A sensible default selection to present to the user, or submit directly.
final selectedVcs = result.recommendedMaximumVCs;
```

`allVaultCredentials` is the `List<VerifiableCredential>` you load from your
own storage. Use `result.groups` to enforce per-group minimum and maximum
selection counts when building a selection UI.

### Step 3 — Submit (or reject) the Verifiable Presentation (VP)

Use `IotaShareResponseService` to build a signed VP from the selected
credentials and POST it to the verifier. It handles both PEX and DCQL
responses internally and uses the request `nonce` and `clientId` to bind the
presentation for replay protection.

`IotaShareResponseService` needs a `DidSigner` that controls the holder's
signing key. In a real application this comes from your wallet integration;
the snippet below builds one from an `ssi` wallet:

```dart
final wallet = PersistentWallet(InMemoryKeyStore());
final keyPair = await wallet.generateKey(keyType: KeyType.ed25519);

final didManager = DidKeyManager(wallet: wallet, store: InMemoryDidStore());
await didManager.addVerificationMethod(keyPair.id);

final signer = await didManager.getSigner(
  didManager.assertionMethod.first,
  signatureScheme: SignatureScheme.ed25519,
);
```

Then submit (or reject) the presentation:

```dart
final responseService = IotaShareResponseService(
  signer: signer,
  trustedVerifiersList: ['verifier.example.com'],
);

// On user approval — build and submit the VP.
final redirectUri = await responseService.submitShareResponse(
  shareRequest: shareRequest,
  selectedCredentials: selectedVcs.cast<ParsedVerifiableCredential<dynamic>>(),
  acceptResponseUri: shareRequest.request.acceptResponseUri,
);

// On user rejection — notify the verifier.
await responseService.rejectShareResponse(
  shareRequest: shareRequest,
  rejectResponseUri: shareRequest.request.rejectResponseUri,
);
```

Both methods return the redirect `Uri` that the verifier optionally includes
in its response. When non-`null`, send the user to this URL to complete the
flow on the verifier's side (for example, back to the verifier's web app);
when `null`, the verifier expects no follow-up navigation. Both methods throw
a `TdkException` with code `submission_failed` if the call fails.

### Step 4 — Persist a consent record

After a successful VP submission, call `IotaConsentRecordService.saveConsentRecord()`
to store a history entry for the share event. The service is storage-agnostic —
you supply the backend by implementing `ConsentStorage`.

#### Using the built-in Flutter Secure Storage backend

If your app already depends on `affinidi_tdk_vault_flutter_utils`, use the
provided `FlutterSecureConsentStorage`:

```dart
import 'package:affinidi_tdk_vault_flutter_utils/vault_flutter_utils.dart';
import 'package:affinidi_tdk_vault_iota/affinidi_tdk_vault_iota.dart';

final consentService = IotaConsentRecordService(
  store: FlutterSecureConsentStorage(),
  cryptography: myCryptographyService,
  shareResponseService: responseService,
);

// Call this after a successful submitShareResponse:
await consentService.saveConsentRecord(
  shareRequest: shareRequest,
  verifierMetadata: verifierMetadata,
  profileId: profileId,
  profileName: profileName,
  vaultId: holderVaultId,
  sharedVcs: selectedVcs,
  claimedVcTypesCsv: 'EmailV1VC,PhoneNumberV1VC',
  isAutoShareEnabled: false,
);
```

#### Request fingerprint (computed by the SDK)

You no longer compute a `requestHash`. The SDK derives an internal request
fingerprint from the `shareRequest` (the verifier `client_id` plus the sorted
credential-group ids — PEX input-descriptor ids or DCQL credential-query ids)
and the `vaultId`, and uses the **same** derivation for both `saveConsentRecord`
and `tryAutomaticConsent`. Because the SDK owns this computation, an auto-consent
lookup can never silently miss due to a mismatched, caller-computed hash.

#### Bringing your own storage backend

Implement `ConsentStorage` with any persistence technology you prefer
(Drift, Hive, SQLite, a remote API, etc.). If your backend also supports
enumerating the full consent history, implement `EnumerableConsentStorage`:

```dart
class MyConsentStore implements EnumerableConsentStorage {
  @override
  Future<void> saveOrUpdate(IotaConsentRecord record) async {
    // upsert by record.hash in your database
  }

  @override
  Future<IotaConsentRecord?> findByRequestHash(String requestHash) async {
    // return the most recent matching record, or null
  }

  @override
  Future<List<IotaConsentRecord>> findAllByRequestHash(String requestHash) async {
    // return all matching records, or an empty list
  }

  @override
  Future<List<IotaConsentRecord>> listAll() async {
    // return every stored record, or an empty list
  }

  @override
  Future<bool> deleteByHash(String hash) async {
    // delete the record matching hash; return whether one existed
  }
}

final consentService = IotaConsentRecordService(
  store: MyConsentStore(),
  cryptography: myCryptographyService,
  shareResponseService: responseService,
);
```

#### Deleting a consent record

Call `deleteConsentRecord` when the user removes an entry from their consent
history (e.g. from a "Manage consent" screen):

```dart
await consentService.deleteConsentRecord(hash: record.hash);
```

Throws a `TdkException` with code `consent_record_not_found` if `hash` does
not match any stored record, or `failed_to_delete_consent_record` if the
underlying storage operation fails.

## Filtering by issuer

A W3C credential's `issuer` can be a string (`"issuer": "did:..."`) or an
object (`"issuer": {"id": "did:..."}`). Credentials signed with the Dart `ssi`
library use the object form. A `"type": "string"` filter on `$.issuer` alone
does not match object-form issuers, so a verifier that filters by issuer should
use one of the shapes below. Both match either issuer form.

For PEX, use this field in the input descriptor's `constraints.fields`:

```json
{
  "path": ["$.issuer.id", "$.issuer", "$.vc.issuer.id", "$.vc.issuer"],
  "filter": { "type": "string", "const": "did:example:issuer" }
}
```

Keep the paths in this order and keep `"type": "string"` in the filter:

- The order is required. The
  [DIF Presentation Exchange spec](https://identity.foundation/presentation-exchange/spec/v2.1.1/#input-descriptor-object)
  says the `path` array "MUST be evaluated from 0-index forward, breaking as
  soon as a Field Query Result is found". For an object-form issuer,
  `$.issuer` resolves to the object, evaluation stops there and the string
  filter fails, so `$.issuer.id` has to come first.
- Keep `$.issuer` in the list. When vault_iota routes identity verification
  descriptors, it recognises an issuer filter only on `$.issuer`, `$.vc.issuer`
  or `$.iss`, with `"type": "string"` and a `const` or `pattern`. It strips the
  `^` and `$` anchors from a pattern and compares the rest with the trusted
  issuer list as plain text, so use `const` for the issuer, or a pattern with no
  escaped characters. An escaped dotted DID such as `^did:web:idv\.example\.com$`
  is treated as a claimed descriptor, not an identity verification one.
- Without `"type": "string"`, a `pattern` filter is not applied to an object.
  vault_iota tries every path, so `$.issuer` would then pass any object-form
  issuer.

For DCQL, add one claim per issuer form to the `ldp_vc` credential query and
accept either through `claim_sets`. vault_iota reads the issuer in its object
form whichever form the credential uses, so `iss_obj` is the claim that matches
here and an `["issuer"]` claim with a DID in `values` never matches. `iss_str`
covers DCQL engines that read the credential's JSON as written.

```json
{
  "claims": [
    { "id": "iss_str", "path": ["issuer"], "values": ["did:example:issuer"] },
    { "id": "iss_obj", "path": ["issuer", "id"], "values": ["did:example:issuer"] }
  ],
  "claim_sets": [["iss_str"], ["iss_obj"]]
}
```

## Security considerations

### Replay attack protection

`ShareFlowService` enforces nonce uniqueness based on OID4VP spec, calling
`validateOid4vpRequest` with the same JWT nonce a second time (while the JWT
is still within its `exp` window) throws a `TdkException` with code
`replay_detected`.

By default, nonces are tracked in an **in-memory cache** scoped to the
`ShareFlowService` instance. This means replay protection does not survive a
process restart. Each nonce is kept until the `exp` of its request. The cache
holds at most 10,000 unexpired nonces; once it is full, a fresh request is
refused with `replay_cache_full` rather than an older nonce being forgotten,
and requests are accepted again as older ones expire.

A request whose `exp - iat` is longer than ten minutes is refused with
`invalid_or_expired_jwt` before its nonce is recorded, so every stored nonce
expires within about eleven minutes (ten plus the 60-second `iat` tolerance)
and a full cache empties on its own. If your requests legitimately live
longer, pass a larger `maxRequestLifetime` to `ShareFlowService`. For persistent cross-session protection, implement the
`NonceReplayStore` interface to back it with durable storage, then inject it
via the `replayCache` parameter:

```dart
class MyPersistentNonceStore implements NonceReplayStore {
  @override
  Future<bool> record(String nonce, int expEpochSeconds) async {
    // Check and store in your database; return false only if already seen.
    // If a fresh nonce cannot be stored, throw so the request is refused.
    return myDb.recordNonce(nonce, expEpochSeconds);
  }
}

final service = ShareFlowService(
  cryptography: myCryptographyService,
  replayCache: MyPersistentNonceStore(),
);
```

### Trusted verifiers list

`IotaShareResponseService` requires a non-empty `trustedVerifiersList` of
plain host names. Before posting the Verifiable Presentation, it checks that
the `response_uri` from the OID4VP request belongs to one of those hosts —
preventing a compromised or malicious request from redirecting your VP to an
attacker-controlled server.

```dart
final responseService = IotaShareResponseService(
  signer: mySigner,
  trustedVerifiersList: ['verifier.example.com', 'other-verifier.example.com'],
);
```

Rules for entries in `trustedVerifiersList`:

- Must be plain host names — no scheme (`https://`), no path, no port, no query string.
- The check is case-insensitive.
- Passing an empty list throws `empty_trusted_verifiers_list` immediately at construction time.
- A response URI whose host is not in the list throws `untrusted_response_uri` before any network call is made.

## Error handling

All errors are thrown as `TdkException` with one of the following codes:

| Code | Description |
|------|-------------|
| `parse_failure` | The `request` query parameter is absent, the JWT could not be decoded, or a required payload field is missing. |
| `invalid_or_expired_jwt` | The JWT signature is invalid, the token has expired, or it lives longer than allowed (`exp - iat` over ten minutes by default). |
| `invalid_client_id_scheme` | The `client_id_scheme` in the request is not `did`. |
| `invalid_audience` | The JWT `aud` claim does not match the `walletDid` passed to `validateOid4vpRequest`. |
| `missing_client_id` | The `client_id` field is missing from the request. |
| `invalid_client_id` | An empty `clientId` was passed to the verifier metadata service. |
| `invalid_response_mode` | `response_mode` is not `direct_post`. |
| `invalid_response_type` | `response_type` is not `vp_token`. |
| `invalid_response_uri` | The response URI is malformed, not HTTPS, or contains an IP address or invalid hostname. |
| `untrusted_response_uri` | The response URI host is not in the `trustedVerifiersList` passed to `IotaShareResponseService`. |
| `empty_trusted_verifiers_list` | `IotaShareResponseService` was constructed with an empty `trustedVerifiersList`. |
| `invalid_presentation_definition` | The Presentation Definition is structurally invalid. |
| `invalid_dcql_query` | The DCQL query is structurally invalid. |
| `unsupported_multiple_idv_types` | An IDV input descriptor requests more than two VC types. |
| `replay_detected` | The OID4VP request nonce has already been consumed — indicates a JWT replay attempt. |
| `replay_cache_full` | The request is fresh, but the nonce replay store already holds as many unexpired nonces as it allows (10,000 for the default in-memory cache). The request is refused; it is not a replay. |
| `empty_credentials` | `submitShareResponse` was called with an empty credentials list. |
| `incomplete_credential_selection` | The selected credentials do not cover every required DCQL credential query. |
| `submission_failed` | Submitting the VP to the verifier callback failed (network error, invalid state, or non-2xx response). |
| `failed_to_fetch_verifier_metadata` | The verifier's client metadata could not be fetched or parsed. |
| `failed_to_persist_consent_record` | Persisting a consent record to the `ConsentStorage` backend failed. |
| `failed_to_read_consent_record` | Reading a consent record from the `ConsentStorage` backend failed. |
| `failed_to_delete_consent_record` | Deleting a consent record from the `ConsentStorage` backend failed. |
| `consent_record_not_found` | `IotaConsentRecordService.deleteConsentRecord` was called with a hash that does not match any stored record. |

## Support & feedback

If you face any issues or have suggestions, please don't hesitate to contact us using [this link](https://share.hsforms.com/1i-4HKZRXSsmENzXtPdIG4g8oa2v).

### Reporting technical issues

If you have a technical issue with the package's codebase, you can also create an issue directly in GitHub.

1. Ensure the bug was not already reported by searching on GitHub under
   [Issues](https://github.com/affinidi/affinidi-tdk-dart/issues).

2. If you're unable to find an open issue addressing the problem,
   [open a new one](https://github.com/affinidi/affinidi-tdk-dart/issues/new).
   Be sure to include a **title and clear description**, as much relevant information as possible,
   and a **code sample** or an **executable test case** demonstrating the expected behaviour that is not occurring.

## Contributing

Want to contribute?

Head over to our [CONTRIBUTING](https://github.com/affinidi/affinidi-tdk-dart/blob/main/CONTRIBUTING.md) guidelines.
