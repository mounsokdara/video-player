import 'dart:math' as math;

class MiniSpring {
  MiniSpring(
    this.value, {
    this.restDistance = 0.35,
    this.restVelocity = 8.0,
  }) : target = value;

  double value;
  double velocity = 0;
  double target;

  final double restDistance;
  final double restVelocity;

  double _stiffness = 150;
  double _damping = 2 * 0.62 * math.sqrt(150);

  void configure({required double stiffness, required double zeta}) {
    _stiffness = stiffness;
    _damping = 2 * zeta * math.sqrt(stiffness);
  }

  void snap(double v) {
    value = v;
    target = v;
    velocity = 0;
  }

  bool get atRest =>
      (value - target).abs() <= restDistance && velocity.abs() <= restVelocity;

  void step(double dt) {
    final accel = -_stiffness * (value - target) - _damping * velocity;
    velocity += accel * dt;
    value += velocity * dt;
  }
}
