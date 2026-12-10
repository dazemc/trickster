/// Wall-clock alignment shared by the independent 1 Hz samplers.
library;

/// The delay from [now] to the next whole [interval] boundary on the wall
/// clock.
///
/// Each sampler runs on its own timer, so a bar that starts CPU, RAM,
/// temperature, network and GPU sampling at slightly different moments paints
/// one frame per sampler per second. Scheduling the *first* periodic tick with
/// this delay puts every sampler on the same instant, so their emissions share
/// one frame. Later ticks keep running at [interval], so no cadence changes.
///
/// The boundary comes from the wall-clock epoch modulo [interval], not from
/// timer drift, so samplers that resume at different moments realign to the
/// same boundary.
///
/// A [now] exactly on a boundary returns [interval]: the next boundary is a
/// whole period away, and returning zero would duplicate the immediate sample
/// every `start`/`resume` already takes. A non-positive [interval] returns
/// [Duration.zero]; callers always pass a positive interval.
Duration nextSampleDelay(Duration interval, {DateTime? now}) {
  final period = interval.inMicroseconds;
  if (period <= 0) {
    return Duration.zero;
  }
  final current = (now ?? DateTime.now()).microsecondsSinceEpoch;
  final remainder = current % period;
  if (remainder == 0) {
    return interval;
  }
  return Duration(microseconds: period - remainder);
}
