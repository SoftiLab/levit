class BenchmarkProfile {
  final int asyncComputedIterations;
  final int complexGraphIterations;
  final int batchIterations;
  final int fanInInputs;
  final int fanInUpdates;
  final int fanOutDependents;
  final int fanOutUpdates;
  final int rapidMutationIterations;
  final int scopedDiIterations;
  final int computedChainIterations;
  final int computedChainRunIterations;

  const BenchmarkProfile({
    required this.asyncComputedIterations,
    required this.complexGraphIterations,
    required this.batchIterations,
    required this.fanInInputs,
    required this.fanInUpdates,
    required this.fanOutDependents,
    required this.fanOutUpdates,
    required this.rapidMutationIterations,
    required this.scopedDiIterations,
    required this.computedChainIterations,
    required this.computedChainRunIterations,
  });
}

class BenchmarkConfig {
  /// Each size is the work in one sample. The dashboard runs every framework
  /// at least 75 times, warmups included, so size new workloads by their slowest implementation.
  static const BenchmarkProfile productionProfile = BenchmarkProfile(
    asyncComputedIterations: 100,
    complexGraphIterations: 10000,
    batchIterations: 1000,
    fanInInputs: 1000,
    fanInUpdates: 10,
    fanOutDependents: 1000,
    fanOutUpdates: 10,
    rapidMutationIterations: 100000,
    scopedDiIterations: 1000,
    computedChainIterations: 1000,
    computedChainRunIterations: 10,
  );

  static const BenchmarkProfile testProfile = BenchmarkProfile(
    asyncComputedIterations: 20,
    complexGraphIterations: 500,
    batchIterations: 200,
    fanInInputs: 100,
    fanInUpdates: 2,
    fanOutDependents: 100,
    fanOutUpdates: 2,
    rapidMutationIterations: 20000,
    scopedDiIterations: 200,
    computedChainIterations: 80,
    computedChainRunIterations: 80,
  );

  static BenchmarkProfile _profile = productionProfile;
  static String _profileName = 'production';

  static int get asyncComputedIterations => _profile.asyncComputedIterations;
  static int get complexGraphIterations => _profile.complexGraphIterations;
  static int get batchIterations => _profile.batchIterations;
  static int get fanInInputs => _profile.fanInInputs;
  static int get fanInUpdates => _profile.fanInUpdates;
  static int get fanOutDependents => _profile.fanOutDependents;
  static int get fanOutUpdates => _profile.fanOutUpdates;
  static int get rapidMutationIterations => _profile.rapidMutationIterations;
  static int get scopedDiIterations => _profile.scopedDiIterations;
  static int get computedChainIterations => _profile.computedChainIterations;
  static int get computedChainRunIterations =>
      _profile.computedChainRunIterations;

  static void useProductionProfile() {
    _profile = productionProfile;
    _profileName = 'production';
  }

  static void useTestProfile() {
    _profile = testProfile;
    _profileName = 'test';
  }

  static String get profileName => _profileName;
}
