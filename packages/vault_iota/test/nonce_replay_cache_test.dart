import 'package:affinidi_tdk_vault_iota/src/utils/nonce_replay_cache.dart';
import 'package:test/test.dart';

void main() {
  group('NonceReplayCache', () {
    test('returns true when recording a fresh nonce', () async {
      final cache = NonceReplayCache();

      final isFresh = await cache.record('nonce-1', 9999999999);

      expect(isFresh, isTrue);
    });

    test(
      'returns false when recording the same nonce twice before expiry',
      () async {
        final cache = NonceReplayCache();

        final first = await cache.record('nonce-1', 9999999999);
        final second = await cache.record('nonce-1', 9999999999);

        expect(first, isTrue);
        expect(second, isFalse);
      },
    );

    test(
      'treats a nonce as fresh again after its stored expiry has passed',
      () async {
        final cache = NonceReplayCache();

        final first = await cache.record('nonce-1', 0);
        final second = await cache.record('nonce-1', 9999999999);

        expect(first, isTrue);
        expect(second, isTrue);
      },
    );

    test(
      'keeps a nonce with a far-future exp only for maxRequestLifetime',
      () async {
        var clock = DateTime.utc(2026, 12, 11);
        final cache = NonceReplayCache(now: () => clock);
        final farFuture =
            clock.add(const Duration(days: 3650)).millisecondsSinceEpoch ~/
            1000;

        expect(await cache.record('nonce-1', farFuture), isTrue);
        clock = clock.add(
          NonceReplayCache.maxRequestLifetime - const Duration(seconds: 1),
        );
        expect(await cache.record('nonce-1', farFuture), isFalse);
        clock = clock.add(const Duration(seconds: 2));
        expect(await cache.record('nonce-1', farFuture), isTrue);
      },
    );

    test('refuses new nonces once maxEntries are held', () async {
      var clock = DateTime.utc(2026, 12, 11);
      final cache = NonceReplayCache(now: () => clock);
      final exp =
          clock.add(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;

      for (var i = 0; i < NonceReplayCache.maxEntries; i++) {
        expect(await cache.record('nonce-$i', exp), isTrue);
      }
      expect(await cache.record('one-more', exp), isFalse);

      clock = clock.add(const Duration(minutes: 6));
      expect(await cache.record('one-more', exp + 3600), isTrue);
    });

    test('does not purge non-expired entries', () async {
      final cache = NonceReplayCache();

      final first = await cache.record('nonce-1', 9999999999);
      final second = await cache.record('nonce-2', 9999999999);
      final replay = await cache.record('nonce-1', 9999999999);

      expect(first, isTrue);
      expect(second, isTrue);
      expect(replay, isFalse);
    });
  });
}
