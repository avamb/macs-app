/// Times in the VENUE's zone (spec 69, appendix B.1): the phone's own zone
/// decides nothing about which day a session is on.
library;

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

bool _ready = false;

void _ensure() {
  if (_ready) return;
  tzdata.initializeTimeZones();
  _ready = true;
}

tz.Location? _locationOf(String name) {
  if (name.isEmpty) return null;
  _ensure();
  try {
    return tz.getLocation(name);
  } catch (_) {
    return null;
  }
}

/// [t] as wall-clock fields of [zone]. An empty or unknown zone falls back to
/// the phone's. Use the result for display and calendar days only.
DateTime venueWall(DateTime t, String zone) {
  final loc = _locationOf(zone);
  if (loc == null) return t.toLocal();
  return tz.TZDateTime.from(t.toUtc(), loc);
}

/// The calendar day of [t] in [zone], as a plain date (midnight).
DateTime venueDay(DateTime t, String zone) {
  final w = venueWall(t, zone);
  return DateTime(w.year, w.month, w.day);
}
