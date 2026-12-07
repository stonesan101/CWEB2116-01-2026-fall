import 'package:flutter_application_1/services/health_api.dart';

/// A fake backend health check (#10, #54) for widget tests, so they never
/// send a real GET /api/health or print a "Backend health" line.
Future<HealthStatus> serverDown() async => HealthStatus.unreachable;
