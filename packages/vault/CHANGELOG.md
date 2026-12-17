## 5.0.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(vault): refuse common backup passphrases (#318).

- BREAKING CHANGE: `PassphrasePolicy` refuses common passphrases, such as
    `Password123!`, by default (`rejectCommon` is `true`). That covers
    `PassphrasePolicy.standard` and any policy built without
    `rejectCommon: false`. A refused passphrase gives the new violation
    `PassphraseViolation.tooCommon` (`too_common`). `createBackup` now throws
    `PassphrasePolicyException` with that violation for passphrases that 4.0.x
    accepted, so map `too_common` to a message. A `switch` over
    `PassphraseViolation` must handle the new value.
    `PassphrasePolicy(rejectCommon: false)` turns the rule off.
    `restoreBackup` does not apply the policy, so existing backups still
    restore.

## 4.0.2

 - Update a dependency to the latest release.

## 4.0.1

 - **FIX**: require ssi 3.9.7 so JWT credentials with a forged issuer are rejected (#315).

## 4.0.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**: backup restore (#226).

- BREAKING CHANGE: `VaultStore` now implements `Restorable`. External
	classes declared with `implements VaultStore` must implement `export`,
	`validateImport`, `isEmpty`, `clearAllData`, `import`, and `rollbackImport`.
	Classes declared with `extends VaultStore` require no additional methods:
	they inherit the backup and restore implementation, and their existing
	`clear()` implementation is used by `clearAllData()`.
- Add encrypted Vault backup and restore, including repository-scoped and named
	restorable components, passphrase policy validation, schema migration, and
	interrupted-restore recovery.
- Minimize the lifetime of plaintext Vault backup data during encryption.

## 3.0.1

 - Update a dependency to the latest release.

## 3.0.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**: adopt new optimised endpoints for profile operations (#92).



### Breaking Changes

 - `ProfileRepository.createProfile(...)` now returns the created `Profile`.
 - `ProfileAccessSharing.receiveItemAccess(...)` now accepts the receiving `profile` instead of `accountIndex` and returns the updated `Profile`.
 - `Vault.addSharedProfile(...)` now returns the updated `Profile` with refreshed `sharedStorages`.
 - `Vault.acceptSharedItems(...)` now returns the updated `Profile` with refreshed `sharedStorages`.

### Added

 - Added `Vault.getProfileById(...)` for targeted profile lookup.
 - Added `Vault.getSharedStorageByOwnerId(...)` for direct shared storage lookup by owner profile id.
 - Added `Vault.getStorageUsage(profileId: ...)` for per-profile repository usage checks.
 - Added `unsupported_profile_storage_usage_reporting` for repositories that do not support profile-scoped usage reporting.

### Changed

 - `Vault.listProfiles()` now caches profile lists and invalidates that cache on repository mutations, reducing repeated lookups in sharing and shared item read flows.

### Migration

 - If you implement `ProfileRepository`, return a fully initialized `Profile` from `createProfile(...)`.
 - If you implement `ProfileAccessSharing`, update `receiveItemAccess(...)` to accept a `Profile` and return the refreshed `Profile`.
 - Update shared profile and shared item acceptance calls to use the returned `Profile` instead of reloading state separately.

## 2.1.3

 - Update a dependency to the latest release.

## 2.1.2

 - **FIX**: revert cache profiles for shared item reads (#93).

## 2.1.1

 - **FIX**: Improve storage limit error handling and expose vault storage usage API (#85).

## 2.1.0

 - **FEAT**: cache and reuse profile details in share flow (#61).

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

## 1.16.0

### Changes

---

Chore: update example to include method to fetch item metadata

---

## 1.15.0

### Changes

---

feat: add time bound for profile sharing

* Added: Optional expiresAt when sharing profiles, enabling time bound profile access

---

## 1.14.0

### Changes

---

Chore: Dependencies Update 

---


## 1.13.0

### Changes

---

Feat: Time-Bound Sharing for Granular Access

* Added `expiresAt` parameter to `ItemPermissionsPolicy.addPermission()` to configure automatic expiration for shared items
* Shared items (files/folders) can now be shared with a time limit, after which access is automatically revoked by the backend
* If `expiresAt` is not provided, access remains until manually revoked (default behavior)
* `expiresAt` can be set to any date (past or future) to support testing scenarios

---

## 1.12.0

### Changes

---

Feat: Granular File and Folder Sharing

* Added `shareItem` method to share individual files/folders with specific permissions (read, write, or all)
* Added `revokeNodeAccess` method to revoke access to specific files/folders
* Added `getNodeAccess` method to retrieve access permissions for files/folders

---

## 1.11.2

### Changes

---

Chore: Dependencies Update 

---

## 1.10.1

### Changes

---

Chore: Combine CredentialStorage and FileStorage in SharedStorage interface 

---

## 1.10.0

### Changes

---

Chore: Dependencies Update 

---

## 1.9.0

### Changes

---

Chore: Dependencies Update 

---

## 1.8.0

### Changes

---

Chore: Dependencies Update 

---

## 1.7.0

### Changes

---

Fix: Dependencies Update (ssi)

---

## 1.5.0

### Changes

---

Fix: Dependencies Update


## 1.4.0

### Changes

---

Feat: Implement Progress Callback


## 1.3.0

### Changes

---

Fix: Dependencies Update


## 1.1.0

### Changes

---

Promote package for the stable release, which encapsulates these feature(s):

* Enables Vault creation using the Wallet implementation from the [SSI package](https://pub.dev/packages/ssi).

* Supports creating, managing, and deleting cloud profiles via Affinidi’s services using the [Affinidi Vault Data Manager package](https://pub.dev/packages/affinidi_tdk_vault_data_manager).

* Provides the ability to share cloud profiles and retrieve shared profiles.


---

## 1.0.0-dev.2

- Initial version.
