final class DerivationConfig {
  const DerivationConfig({
    this.mergeWindow = const Duration(minutes: 10),
    this.pairWindow = const Duration(minutes: 10),
    this.repayWindow = const Duration(hours: 2),
    this.autoThreshold = 0.8,
    this.pendingThreshold = 0.5,
  });

  final Duration mergeWindow;
  final Duration pairWindow;
  final Duration repayWindow;
  final double autoThreshold;
  final double pendingThreshold;
}
