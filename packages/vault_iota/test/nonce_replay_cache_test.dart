import 'package:affinidi_tdk_vault_iota/affinidi_tdk_vault_iota.dart';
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

    test('keeps a nonce until the exp of its request, however far', () async {
      final start = DateTime.utc(2026, 12, 11);
      var clock = start;
      final cache = NonceReplayCache(now: () => clock);
      const lifetime = Duration(days: 30);
      final exp = start.add(lifetime).millisecondsSinceEpoch ~/ 1000;

      expect(await cache.record('nonce-1', exp), isTrue);
      // Forgetting it earlier would let the same request be used again
      // while it is still valid.
      for (final later in const [Duration(hours: 25), Duration(days: 29)]) {
        clock = start.add(later);
        expect(await cache.record('nonce-1', exp), isFalse, reason: '$later');
      }
      clock = start.add(lifetime + const Duration(seconds: 1));
      expect(await cache.record('nonce-1', exp), isTrue);
    });

    test('refuses new nonces once maxEntries are held', () async {
      var clock = DateTime.utc(2026, 12, 11);
      final cache = NonceReplayCache(now: () => clock);
      final exp =
          clock.add(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;

      for (var i = 0; i < NonceReplayCache.maxEntries; i++) {
        expect(await cache.record('nonce-$i', exp), isTrue);
      }
      // A full cache is not a replay, so it says so with its own code.
      await expectLater(
        cache.record('one-more', exp),
        throwsA(
          isA<TdkException>().having(
            (e) => e.code,
            'code',
            TdkExceptionType.replayCacheFull.code,
          ),
        ),
      );
      // A nonce it already holds is still reported as a replay.
      expect(await cache.record('nonce-0', exp), isFalse);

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
