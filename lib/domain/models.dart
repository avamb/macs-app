/// Plain data types shared by the screens and the repositories.
library;

enum DeviceRole { organizer, controller }

/// Which screens a device may open. The server enforces the same rules;
/// the app only hides what the device could not use anyway.
class DeviceInfo {
  const DeviceInfo({
    required this.name,
    required this.role,
    this.guestListAllowed = false,
  });

  final String name;
  final DeviceRole role;

  /// A scanner sees the guest list only when the organizer enabled it in the pass.
  final bool guestListAllowed;

  bool get isOrganizer => role == DeviceRole.organizer;
  bool get canSeeControllers => isOrganizer;
  bool get canSeeSummary => isOrganizer;
  bool get canSeeGuests => isOrganizer || guestListAllowed;
}

class EventSession {
  const EventSession({
    required this.id,
    required this.name,
    required this.venue,
    required this.startsAt,
    required this.entered,
    required this.total,
  });

  final String id;
  final String name;
  final String venue;
  final DateTime startsAt;
  final int entered;
  final int total;
}

enum SessionBucket { today, upcoming, past }

enum GuestStatus { valid, revoked }

class Guest {
  const Guest({
    required this.ticketId,
    required this.code,
    required this.orderNo,
    required this.name,
    required this.category,
    this.seat,
    this.vip = false,
    this.entered = false,
    this.enteredAt,
    this.status = GuestStatus.valid,
  });

  final String ticketId;
  final String code;
  final String orderNo;
  final String name;
  final String category;
  final String? seat;
  final bool vip;
  final bool entered;
  final DateTime? enteredAt;
  final GuestStatus status;

  Guest copyWith({bool? entered, DateTime? enteredAt}) => Guest(
        ticketId: ticketId,
        code: code,
        orderNo: orderNo,
        name: name,
        category: category,
        seat: seat,
        vip: vip,
        entered: entered ?? this.entered,
        enteredAt: enteredAt ?? this.enteredAt,
        status: status,
      );
}

/// Green, red or yellow on the scan screen.
enum ScanVerdict { valid, invalid, alreadyUsed }

enum ScanReason { notFound, wrongSession, revoked }

class ScanResult {
  const ScanResult({
    required this.verdict,
    this.reason,
    this.guest,
    this.enteredAt,
  });

  final ScanVerdict verdict;
  final ScanReason? reason;
  final Guest? guest;

  /// For [ScanVerdict.alreadyUsed]: when the first pass happened.
  final DateTime? enteredAt;

  bool get isVip => guest?.vip ?? false;
}

enum LinkState { online, offline, syncing }

class ScanStatus {
  const ScanStatus({
    required this.entered,
    required this.total,
    required this.connection,
    required this.unsynced,
  });

  final int entered;
  final int total;
  final LinkState connection;
  final int unsynced;
}

class SummaryRow {
  const SummaryRow({required this.label, required this.entered, required this.total});
  final String label;
  final int entered;
  final int total;
}

class RecentScan {
  const RecentScan({
    required this.at,
    required this.guestName,
    required this.verdict,
    required this.gate,
  });
  final DateTime at;
  final String guestName;
  final ScanVerdict verdict;
  final String gate;
}

class SessionSummary {
  const SessionSummary({
    required this.byCategory,
    required this.byGate,
    required this.recent,
    required this.conflicts,
  });
  final List<SummaryRow> byCategory;
  final List<SummaryRow> byGate;
  final List<RecentScan> recent;
  final int conflicts;
}

class ScannerDevice {
  const ScannerDevice({
    required this.id,
    required this.name,
    required this.lastSeen,
    required this.active,
  });
  final String id;
  final String name;
  final DateTime lastSeen;
  final bool active;

  ScannerDevice copyWith({bool? active}) => ScannerDevice(
        id: id,
        name: name,
        lastSeen: lastSeen,
        active: active ?? this.active,
      );
}

class ScannerPass {
  const ScannerPass({
    required this.id,
    required this.name,
    required this.validUntil,
    required this.guestListAllowed,
    required this.active,
    required this.devices,
  });
  final String id;
  final String name;
  final DateTime validUntil;
  final bool guestListAllowed;
  final bool active;
  final List<ScannerDevice> devices;

  ScannerPass copyWith({bool? active, List<ScannerDevice>? devices}) => ScannerPass(
        id: id,
        name: name,
        validUntil: validUntil,
        guestListAllowed: guestListAllowed,
        active: active ?? this.active,
        devices: devices ?? this.devices,
      );
}
