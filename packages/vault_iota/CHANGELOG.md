- The default `NonceReplayCache` holds at most 10,000 unexpired nonces.
    When it is full, a fresh request is refused with the new code
    `replay_cache_full`; `replay_detected` still means a replay. A custom
    `NonceReplayStore` that cannot record a fresh nonce should throw rather
    than return `false`.

## 1.0.3

 - **FIX**: require ssi 3.9.7 so JWT credentials with a forged issuer are rejected (#315).

## 1.0.2

 - **DOCS**: describe and test issuer filters for vault_iota (#269).

## 1.0.1

 - **FIX**: republish for cryptography 4.0.0 compatibility (#245).

## 1.0.0
- chore: Promote vault_iota to a stable release

## 1.0.0-dev.1

- BREAKING CHANGE: `ConsentStorage` adds `deleteByHash(...)`. External
	implementations and test doubles must implement the method and return whether
	a matching consent record was removed.
- BREAKING CHANGE: `IotaConsentRecordServiceInterface` adds
	`deleteConsentRecord(...)`. External implementations and test doubles must add
	the method to their override.
- Add `IotaConsentRecordService.deleteConsentRecord(...)`, reporting
	`consent_record_not_found` when no record matches and
	`failed_to_delete_consent_record` when storage deletion fails.

## 1.0.0-dev

- Initial version.
