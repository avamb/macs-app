/// Bodies of `/v1/scanner-app/*` (spec 69, appendix A).
library;

import '../domain/models.dart';
import 'token_store.dart';

/// One session object of `/v1/scanner-app/sessions[/{id}]` (appendix B).
/// Unknown fields are ignored; a missing required one is a [FormatException].
EventSession parseSession(Object? raw) {
  if (raw is! Map) throw const FormatException('session is not an object');
  final j = raw.cast<String, dynamic>();
  final counters = requireMap(j, 'counters');
  int count(String key) {
    final v = counters[key];
    if (v is num) return v.toInt();
    throw FormatException('"counters.$key" is missing or not a number');
  }

  final doors = j['doors_open_at'];
  final venue = j['venue_name'];
  final control = j['control_only'];
  return EventSession(
    id: requireString(j, 'session_id'),
    name: requireString(j, 'title'),
    venue: venue is String ? venue : '',
    startsAt: requireTime(j, 'start_at'),
    endsAt: requireTime(j, 'end_at'),
    doorsOpenAt: doors == null ? null : requireTime(j, 'doors_open_at'),
    venueTimezone: requireString(j, 'venue_timezone'),
    status: requireString(j, 'status'),
    controlOnly: control == true,
    entered: count('entered'),
    total: count('tickets_total'),
  );
}

/// The body of the list route. [SessionsSnapshot.receivedAt] is set by the
/// caller.
SessionsSnapshot parseSessionsList(Map<String, dynamic> j,
    {required DateTime receivedAt, bool fromCache = false}) {
  requireTime(j, 'server_time');
  final list = j['sessions'];
  if (list is! List) {
    throw const FormatException('"sessions" is missing or not a list');
  }
  return SessionsSnapshot(
    [for (final s in list) parseSession(s)],
    receivedAt: receivedAt,
    fromCache: fromCache,
    hasMore: j['has_more'] == true,
  );
}

class ScannerMe {
  const ScannerMe({
    required this.deviceId,
    required this.deviceLabel,
    required this.orgId,
    required this.orgName,
    required this.kind,
    required this.permissions,
    this.passLabel,
  });

  factory ScannerMe.fromJson(Map<String, dynamic> j) {
    final device = (j['device'] as Map?)?.cast<String, dynamic>() ?? const {};
    final org =
        (j['organization'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pass = (j['pass'] as Map?)?.cast<String, dynamic>();
    return ScannerMe(
      deviceId: '${device['id'] ?? ''}',
      deviceLabel: '${device['label'] ?? ''}',
      orgId: '${org['id'] ?? ''}',
      orgName: '${org['name'] ?? ''}',
      kind: j['kind'] == 'pass' ? 'pass' : 'organizer',
      permissions: [for (final p in (j['permissions'] as List? ?? [])) '$p'],
      passLabel: pass == null ? null : '${pass['label'] ?? ''}',
    );
  }

  final String deviceId;
  final String deviceLabel;
  final String orgId;
  final String orgName;

  /// `organizer` or `pass`.
  final String kind;
  final List<String> permissions;
  final String? passLabel;

  bool get isPass => kind == 'pass';

  /// The screens' view of this device. The server sends no "guest names"
  /// flag yet: an organizer sees names, a pass never does.
  DeviceInfo toDeviceInfo() {
    final label = deviceLabel.trim();
    return DeviceInfo(
      name: label.isNotEmpty
          ? label
          : (passLabel?.isNotEmpty ?? false)
              ? passLabel!
              : orgName,
      role: isPass ? DeviceRole.controller : DeviceRole.organizer,
      guestListAllowed: false,
      canSeeGuestNames: !isPass,
    );
  }
}
