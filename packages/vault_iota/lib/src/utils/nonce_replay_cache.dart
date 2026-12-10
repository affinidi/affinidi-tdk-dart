import '../services/nonce_replay_store.dart';

/// An in-memory cache that detects replayed OID4VP request nonces.
///
/// Each nonce is stored alongside the expiry epoch of its originating JWT.
/// Expired entries are purged lazily on every [record] call to prevent
/// unbounded memory growth. A nonce is kept for at most [maxRequestLifetime],
/// so a JWT with a far-future `exp` cannot keep it in memory for good, and at
/// most [maxEntries] nonces are kept: past that, new requests are refused
/// rather than older nonces forgotten. A request valid for longer than
/// [maxRequestLifetime] can be replayed after that, as it can after an app
/// restart; provide a persistent [NonceReplayStore] where that matters.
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

  /// The longest a nonce is kept, whatever the `exp` of its request.
  static const maxRequestLifetime = Duration(hours: 24);

  /// The most nonces kept at once.
  static const maxEntries = 10000;

  final DateTime Function() _now;
  final Map<String, int> _seen = {};

  /// Records [nonce] and returns `true` if it is fresh, `false` if replayed,
  /// or if [maxEntries] unexpired nonces are already held.
  ///
  /// Parameters:
  /// * [nonce] - the nonce from the OID4VP JWT payload.
  /// * [expEpochSeconds] - the `exp` claim from the same JWT (Unix seconds).
  @override
  Future<bool> record(String nonce, int expEpochSeconds) async {
    final now = _nowSeconds();
    _purgeExpired(now);
    if (_seen.containsKey(nonce)) return false;
    if (_seen.length >= maxEntries) return false;
    final latest = now + maxRequestLifetime.inSeconds;
    _seen[nonce] = expEpochSeconds < latest ? expEpochSeconds : latest;
    return true;
  }

  int _nowSeconds() => _now().millisecondsSinceEpoch ~/ 1000;

  /// Removes all entries whose JWT expiry has already passed.
  void _purgeExpired(int now) {
    _seen.removeWhere((_, exp) => exp < now);
  }
}
