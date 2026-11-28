/// Bodies of `/v1/scanner-app/*` (spec 69, appendix A).
library;

import '../domain/models.dart';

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
