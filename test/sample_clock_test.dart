import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/services/sample_clock.dart';

void main() {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);

  test('an exact boundary waits a whole interval', () {
    expect(
      nextSampleDelay(const Duration(seconds: 1), now: epoch),
      const Duration(seconds: 1),
    );
    expect(
      nextSampleDelay(const Duration(seconds: 5), now: epoch),
      const Duration(seconds: 5),
    );
    expect(
      nextSampleDelay(
        const Duration(seconds: 1),
        now: DateTime.fromMillisecondsSinceEpoch(3000),
      ),
      const Duration(seconds: 1),
    );
  });

  test('just after a boundary returns the rest of the interval', () {
    expect(
      nextSampleDelay(
        const Duration(seconds: 1),
        now: DateTime.fromMillisecondsSinceEpoch(1),
      ),
      const Duration(milliseconds: 999),
    );
    expect(
      nextSampleDelay(
        const Duration(seconds: 1),
        now: DateTime.fromMillisecondsSinceEpoch(1500),
      ),
      const Duration(milliseconds: 500),
    );
    expect(
      nextSampleDelay(
        const Duration(seconds: 1),
        now: DateTime.fromMicrosecondsSinceEpoch(1),
      ),
      const Duration(microseconds: 999999),
    );
  });

  test('the delay lands on the next multiple of the interval', () {
    const interval = Duration(seconds: 5);
    const period = 5000 * 1000;
    for (final offset in [0, 1, 999, 1000, 1234, 4999]) {
      final now = DateTime.fromMillisecondsSinceEpoch(offset);
      final delay = nextSampleDelay(interval, now: now);
      final next = now.microsecondsSinceEpoch + delay.inMicroseconds;
      expect(next % period, 0, reason: 'offset $offset');
      expect(delay, greaterThan(Duration.zero));
      expect(delay, lessThanOrEqualTo(interval));
    }
  });

  test('sub-second and odd intervals align to their own period', () {
    expect(
      nextSampleDelay(
        const Duration(milliseconds: 250),
        now: DateTime.fromMillisecondsSinceEpoch(100),
      ),
      const Duration(milliseconds: 150),
    );
    expect(
      nextSampleDelay(
        const Duration(milliseconds: 7),
        now: DateTime.fromMillisecondsSinceEpoch(3),
      ),
      const Duration(milliseconds: 4),
    );
    expect(
      nextSampleDelay(
        const Duration(microseconds: 3),
        now: DateTime.fromMicrosecondsSinceEpoch(1),
      ),
      const Duration(microseconds: 2),
    );
  });

  test('non-positive intervals schedule immediately', () {
    expect(nextSampleDelay(Duration.zero, now: epoch), Duration.zero);
    expect(
      nextSampleDelay(const Duration(seconds: -1), now: epoch),
      Duration.zero,
    );
  });
}
