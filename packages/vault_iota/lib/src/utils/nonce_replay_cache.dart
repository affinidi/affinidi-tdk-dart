import 'package:affinidi_tdk_common/affinidi_tdk_common.dart';

import '../exceptions/tdk_exception_type.dart';
import '../services/nonce_replay_store.dart';

/// An in-memory cache that detects replayed OID4VP request nonces.
///
/// Each nonce is stored alongside the expiry epoch of its originating JWT and
/// kept until that expiry, so a request cannot be used twice while it is
/// valid. Expired entries are purged lazily on every [record] call. At most
/// [maxEntries] nonces are kept, which bounds memory however far away an
/// `exp` is: past that, new requests are refused with `replay_cache_full`
/// rather than older nonces forgotten.
///
/// OID4VP §11.2 requires wallets to enforce nonce uniqueness to prevent an
/// attacker from replaying a captured JWT multiple times within its `exp`
/// window. See https://openid.net/specs/openid-4-verifiable-presentations-1_0.html#section-11.2
///
/// This is the default [NonceReplayStore] used by `ShareFlowService`. It is
/// scoped to the lifetime of the `ShareFlowService` instance, so replay
/// protection resets on every app restart. For persistent cross-session replay
/// protection, provide a [NonceReplayStore] backed by a persistent store (the
/// same approach as `ConsentStorage`).
class NonceReplayCache implements NonceReplayStore {
  /// Creates a [NonceReplayCache]. [now] is for tests.
  NonceReplayCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// The most nonces kept at once.
  static const maxEntries = 10000;

  final DateTime Function() _now;
  final Map<String, int> _seen = {};

  /// Records [nonce] and returns `true` if it is fresh, or `false` if it is a
  /// replay.
  ///
  /// Throws a [TdkException] with code `replay_cache_full` when [nonce] is
  /// fresh but [maxEntries] unexpired nonces are already held.
  ///
  /// Parameters:
  /// * [nonce] - the nonce from the OID4VP JWT payload.
  /// * [expEpochSeconds] - the `exp` claim from the same JWT (Unix seconds).
  @override
  Future<bool> record(String nonce, int expEpochSeconds) async {
    final now = _nowSeconds();
    _purgeExpired(now);
    if (_seen.containsKey(nonce)) return false;
    if (_seen.length >= maxEntries) {
      throw TdkException(
        message:
            'Too many unexpired requests are held to check this one. '
            'Try again once older requests expire.',
        code: TdkExceptionType.replayCacheFull.code,
      );
    }
    _seen[nonce] = expEpochSeconds;
    return true;
  }

  int _nowSeconds() => _now().millisecondsSinceEpoch ~/ 1000;

  /// Removes all entries whose JWT expiry has already passed.
  void _purgeExpired(int now) {
    _seen.removeWhere((_, exp) => exp < now);
  }
}
