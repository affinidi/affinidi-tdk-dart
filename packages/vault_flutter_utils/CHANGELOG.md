## 3.0.5

 - Update a dependency to the latest release.

## 3.0.4

 - Update a dependency to the latest release.

## 3.0.3

 - Update a dependency to the latest release.

## 3.0.2

 - Update a dependency to the latest release.

## 3.0.1

 - Update a dependency to the latest release.

## 3.0.0

> Note: This release has breaking changes.

 - **FIX**: use numeric dev version for vault iota (#240).
 - **FEAT**: add affinidi_tdk_vault_iota package (#102).
 - **BREAKING** **FEAT**: backup restore (#226).

- Implement consent-record deletion through
	`FlutterSecureConsentStorage.deleteByHash(...)`.
- Add consent history backup and restore to `FlutterSecureConsentStorage`,
	including schema validation, empty-destination checks, and rollback of a
	partially imported history.
- Allow consent history to participate in Vault backups by registering
	`FlutterSecureConsentStorage` as a named `Restorable` component.

## 2.0.9

 - **FIX**: Rename entry point for package affinidi_tdk_vault_flutter_utils (#163).

## 2.0.8

 - Update a dependency to the latest release.

## 2.0.7

 - Update a dependency to the latest release.

## 2.0.6

 - **FIX**: update package repository urls (#122).

## 2.0.5

 - Update a dependency to the latest release.

## 2.0.4

 - Update a dependency to the latest release.

## 2.0.3

 - Update a dependency to the latest release.

## 2.0.2

 - Update a dependency to the latest release.

## 2.0.1

 - **FIX**: update packages score (#41).

# Change Log

## 2.0.0

### Changes

---

- BREAKING CHANGE: The minimum supported Dart SDK version has been updated to 3.8.0 (previously 3.6.0).
If your application targets a Dart SDK version below 3.8.0, it will no longer be compatible with TDK and you may encounter dependency resolution or installation errors.
To continue using TDK, please upgrade your application's Dart SDK to 3.8.0 or higher.

---

## 1.15.0

### Changes

---

Chore: Dependencies Update 

---

## 1.14.0

### Changes

---

Chore: Dependencies Update 

---

## 1.11.3

### Changes

---

Chore: Dependencies Update 

---

## 1.11.2

### Changes

---

Chore: Dependencies Update 

---


## 1.11.1

### Changes

---

Chore: Dependencies Update 

---

## 1.11.0

### Changes

---

Chore: Dependencies Update 

---

## 1.10.2

### Changes

---

Chore: Dependencies Update 

---

## 1.10.0

### Changes

---

Chore: Dependencies Update 

---

## 1.9.0

### Changes

---

Fix: Dependencies Update

---

## 1.8.0

### Changes

---

Fix: Remove depdendency override for meta package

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

Fix: Dependencies Update

## 1.3.0

### Changes

---

Fix: Dependencies Update

## 1.0.0

### Changes

---

Promote package for the stable release, which encapsulates these feature(s):

* Provides the Flutter implementation for secure Vault storage.

---

## 1.0.0-dev.2

- Initial version.
