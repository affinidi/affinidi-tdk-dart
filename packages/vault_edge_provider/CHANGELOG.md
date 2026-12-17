## 4.0.3

 - Update a dependency to the latest release.

## 4.0.2

 - Update a dependency to the latest release.

## 4.0.1

 - **FIX**: require ssi 3.9.7 so JWT credentials with a forged issuer are rejected (#315).

## 4.0.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**: backup restore (#226).

- BREAKING CHANGE: `EdgeProfileRepositoryInterface.createProfile(...)` adds
	the optional named `id` parameter. External implementations and test doubles
	must add `String? id` to their override so restore can preserve the original
	profile identifier. Existing direct callers remain compatible because the
	parameter is optional.
- Add durable backup and restore for local profiles, credentials, folders, and
	files, including schema validation and rollback of partially imported data.

## 3.0.1

 - Update a dependency to the latest release.

## 3.0.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**: adopt new optimised endpoints for profile operations (#92).



### Breaking Changes

 - `EdgeProfileRepositoryInterface.createProfile(...)` now returns the generated local profile id.
 - `EdgeProfileRepository.createProfile(...)` now returns the created `Profile`.
 - Configuration error checks must use `profile_not_configured` instead of `profle_not_configured`.

### Changed

 - Newly created edge profiles are returned with initialized file and credential storages, so callers can continue without an additional lookup.

### Migration

 - Update custom `EdgeProfileRepositoryInterface` implementations and test doubles to return the created profile id.
 - Update `ProfileRepository.createProfile(...)` call sites, mocks, and overrides to expect `Future<Profile>`.
 - Rename any string or code comparisons for the configuration error to `profile_not_configured`.

## 2.0.4

 - Update a dependency to the latest release.

## 2.0.3

 - Update a dependency to the latest release.

## 2.0.2

 - Update a dependency to the latest release.

## 2.0.1

 - Update a dependency to the latest release.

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


## 1.6.0

- Dependencies Update 

## 1.5.0

- Dependencies Update 

## 1.2.3

- Dependencies Update 

## 1.2.2

- Dependencies Update 

## 1.2.1

- Dependencies Update 

## 1.2.0

- Dependencies Update 

## 1.0.3

- feat: encryption for drift database content

## 1.0.2

- Dependencies Update 

## 1.0.0

- chore: remove experimental flag

## 1.0.0-dev.6

- Dependencies Update 

## 1.0.0-dev.5

- Dependencies Update 

## 1.0.0-dev.4

- Dependencies Update 

## 1.0.0-dev.3

- Dependencies Update

## 1.0.0-dev.2

- Dependencies Update
- Add example

## 1.0.0-dev.1

- Initial version.
