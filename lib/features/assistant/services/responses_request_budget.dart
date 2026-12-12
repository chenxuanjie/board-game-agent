/// Transport limits applied before choosing documents or reducing context.
abstract final class BoardRequestLimits {
  static const accountBytes = 512 * 1024;
  static const byokBytes = 16 * 1024 * 1024;
}
