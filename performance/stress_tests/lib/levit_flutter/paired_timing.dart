/// Times a Levit scenario against its plain Flutter baseline.
///
/// Debug builds compile code as it runs, so whichever loop runs second would
/// look faster. Both loops are warmed up, then timed in alternating chunks.
/// [beforeLevit] and [beforeBaseline] run before each chunk, outside the
/// timing, for example to mount the widget a chunk updates.
Future<({Duration levit, Duration baseline})> timePaired({
  required int cycles,
  required Future<void> Function() levit,
  required Future<void> Function() baseline,
  Future<void> Function()? beforeLevit,
  Future<void> Function()? beforeBaseline,
  int chunks = 10,
  int warmup = 30,
}) async {
  await beforeLevit?.call();
  for (var i = 0; i < warmup; i++) {
    await levit();
  }
  await beforeBaseline?.call();
  for (var i = 0; i < warmup; i++) {
    await baseline();
  }

  final levitTime = Stopwatch();
  final baselineTime = Stopwatch();
  final perChunk = cycles ~/ chunks;
  for (var chunk = 0; chunk < chunks; chunk++) {
    await beforeLevit?.call();
    levitTime.start();
    for (var i = 0; i < perChunk; i++) {
      await levit();
    }
    levitTime.stop();

    await beforeBaseline?.call();
    baselineTime.start();
    for (var i = 0; i < perChunk; i++) {
      await baseline();
    }
    baselineTime.stop();
  }
  return (levit: levitTime.elapsed, baseline: baselineTime.elapsed);
}
