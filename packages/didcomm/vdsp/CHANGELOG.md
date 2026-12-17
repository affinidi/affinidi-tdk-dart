## 2.0.8

 - **FIX**(didcomm): verify holder JWTs with the key the header names (#326).

## 2.0.7

 - **FIX**: keep DIDComm listeners alive when a message cannot be handled (#320).

- `VdspHolder` and `VdspVerifier` keep listening when a message cannot be
    handled. Errors in a message, and errors thrown by a callback before or
    after an `await`, go to `onError`, which may take the stack trace too.
    Without `onError`, such a message is dropped and logged with
    `dart:developer`, and a callback error is reported to the zone as
    uncaught (`VdspVerifier` used to drop it). Callbacks may return a
    `Future`, which is awaited.

## 2.0.6

 - **FIX**: require ssi 3.9.7 so JWT credentials with a forged issuer are rejected (#315).

## 2.0.5

 - Update a dependency to the latest release.

## 2.0.4

 - Update a dependency to the latest release.

## 2.0.3

 - **FIX**: update package repository urls (#122).

## 2.0.2

 - **FIX**: update package homepage url (#121).

## 2.0.1

 - **FIX**: update packages score (#41).

# Change Log

## 2.0.0

- BREAKING CHANGE: The minimum supported Dart SDK version has been updated to 3.8.0 (previously 3.6.0).
If your application targets a Dart SDK version below 3.8.0, it will no longer be compatible with TDK and you may encounter dependency resolution or installation errors.
To continue using TDK, please upgrade your application's Dart SDK to 3.8.0 or higher.

- BREAKING CHANGE: Dart SSI Major Version Upgrade
TDK depends on Dart SSI, which has been upgraded to a new major version.

Below is the list of all the breaking changes introduced in SSI package:
- BREAKING: VerifiableCredential MUST exist in VC type field (v1).
- BREAKING: VerifiablePresentation MUST exist in VP type fields (v1 & v2).
- BREAKING: Data Integrity proofs require proper @context entries (VC v2 context OR Data Integrity context).
- BREAKING: Service types must use StringServiceType or SetServiceType classes.
- BREAKING: Issuer DID must match proof verificationMethod DID.
- BREAKING: Proof IDs must be unique and non-empty within credentials.
- BREAKING: Proof types cannot be null or empty strings.
- BREAKING: Proof purpose must match document type - VCs use assertionMethod, VPs use authentication.
- BREAKING: Credentials and presentations must be within their validity period for verification.
- BREAKING: SD-JWT credentials validate exp and nbf claims.
- BREAKING: Stricter proof field structure validation.

Migration guide for SSI changes can be seen here
This upgrade introduces breaking changes affecting multiple areas, including:
- Verifiable Credentials
- Verifiable Presentations
- DID Documents

After upgrading, you may experience:
- Compile-time errors due to type changes
- Runtime errors caused by stricter validation rules (for example: “The first element of @context must be a string URI, but found …”)


## 1.0.0

- Release version

## 1.0.0-dev.3

- BREAKING CHANGE: Rename VdspVerifierClient and VdspHolderClient to VdspVerifier and VdspHolder

## 1.0.0-dev.2

- Fix pub.dev score

## 1.0.0-dev.1

- Initial version.
