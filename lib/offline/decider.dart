/// The phone's own verdict, by the offline copy (spec 69, V.4 and G.6).
library;

import '../domain/models.dart';
import 'copy.dart';

/// The server may not answer within this time: the phone decides by the copy
/// (spec 69, V.4; the threshold is configurable).
const kOfflineDecisionTimeout = Duration(milliseconds: 800);

/// A phone whose clock was never compared with the server's (not even in an
/// earlier run) judges the copy's term and the doors-open time this much
/// toward the safe side: a copy counts as expired unless the phone's time is
/// at least this long before `valid_until`, the doors as closed until this
/// long after they open.
const kUnsyncedClockMargin = Duration(hours: 12);

/// Why the phone answered yellow.
enum YellowWhy { notInCopy, copyExpired }

class OfflineDecision {
  const OfflineDecision({
    required this.verdict,
    this.reason,
    this.wireReason,
    this.ticket,
    this.opensAt,
    this.yellow,
    this.ownAt,
  });

  final ScanVerdict verdict;
  final RefusalReason? reason;

  /// The server's name of [reason], for the `offline` block of the record.
  final String? wireReason;
  final CopyTicket? ticket;

  /// For `doors_not_open`.
  final DateTime? opensAt;
  final YellowWhy? yellow;

  /// This phone's own entry the refusal is about, when no ticket is known
  /// (a yellow code the controller let in).
  final DateTime? ownAt;

  bool get admitted => verdict == ScanVerdict.admitted;
}

/// Judges [code] by [copy]. [copy] null or past `valid_until` (at [serverNow])
/// is yellow for every code: the phone does not decide by a copy that may
/// have gone stale (G.6). [margin] moves the term and the doors-open time
/// toward the safe side (see [kUnsyncedClockMargin]). [ownEntryAt] is this
/// phone's own entry of a ticket (the overlay): such a ticket is inside,
/// whatever the copy says. [ownEntryForCode] finds this phone's own entry by
/// the read code: such a code is refused `already_used` even when the copy
/// does not know it, or is missing or too old.
OfflineDecision decideByCopy(
  SessionCopy? copy,
  String code, {
  required DateTime serverNow,
  Duration margin = Duration.zero,
  bool clockTrusted = true,
  DateTime? Function(String ticketId)? ownEntryAt,
  DateTime? Function(String code)? ownEntryForCode,
}) {
  final byCode = ownEntryForCode?.call(code);
  final usable = clockTrusted &&
      copy != null &&
      !copy.needsRefresh &&
      serverNow.add(margin).isBefore(copy.validUntil);
  final known = usable ? copy.index.find(code) : null;
  if (byCode != null && known == null) {
    // let in by this phone, the copy cannot say more
    return OfflineDecision(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.alreadyUsed,
        wireReason: 'already_used',
        ownAt: byCode);
  }
  if (copy == null || !usable) {
    return const OfflineDecision(
        verdict: ScanVerdict.needsDecision,
        wireReason: 'copy_expired',
        yellow: YellowWhy.copyExpired);
  }
  if (copy.session.status == 'cancelled') {
    return const OfflineDecision(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.cancelled,
        wireReason: 'cancelled');
  }
  final hit = known;
  final stored = hit == null ? null : copy.tickets[hit.ticketId];
  final own =
      stored == null ? null : (ownEntryAt?.call(stored.ticketId) ?? byCode);
  final ticket = stored == null || own == null
      ? stored
      : stored.copyWith(
          enteredAt: stored.enteredAt ?? own,
          inside: true,
          firstEntry: stored.firstEntry ?? FirstEntry(at: own),
        );
  if (ticket == null) {
    if (copy.index.isSample(code)) {
      return const OfflineDecision(
          verdict: ScanVerdict.refused,
          reason: RefusalReason.sample,
          wireReason: 'sample');
    }
    return const OfflineDecision(
        verdict: ScanVerdict.needsDecision,
        wireReason: 'not_found',
        yellow: YellowWhy.notInCopy);
  }
  OfflineDecision refuse(RefusalReason r, String wire, {DateTime? opensAt}) =>
      OfflineDecision(
          verdict: ScanVerdict.refused,
          reason: r,
          wireReason: wire,
          ticket: ticket,
          opensAt: opensAt);
  // A revoked code (a reissued ticket's old one) answers as a cancelled ticket.
  if (hit!.revoked) return refuse(RefusalReason.cancelled, 'cancelled');
  if (ticket.state == 'refunded') {
    return refuse(RefusalReason.refunded, 'refunded');
  }
  if (ticket.state == 'cancelled') {
    return refuse(RefusalReason.cancelled, 'cancelled');
  }
  if (ticket.usedWith(exitEnabled: copy.session.exitEnabled)) {
    return refuse(RefusalReason.alreadyUsed, 'already_used');
  }
  final doors = copy.session.doorsOpenAt ??
      copy.session.startAt?.subtract(const Duration(hours: 1));
  if (doors != null && serverNow.subtract(margin).isBefore(doors)) {
    return refuse(RefusalReason.gateNotOpen, 'doors_not_open', opensAt: doors);
  }
  return OfflineDecision(
      verdict: ScanVerdict.admitted, ticket: ticket, wireReason: null);
}

/// Judges a manual mark of [ticketId] (the guest list) by [copy]: the rules
/// of a scan of that ticket. A copy missing or past its term is yellow (the
/// phone does not decide); a ticket the copy does not hold is refused
/// `not_found`; an own entry of this phone, even one whose undo is still
/// pending, counts as inside.
OfflineDecision decideManualByCopy(
  SessionCopy? copy,
  String ticketId, {
  required DateTime serverNow,
  Duration margin = Duration.zero,
  bool clockTrusted = true,
  DateTime? Function(String ticketId)? ownEntryAt,
}) {
  final own = ownEntryAt?.call(ticketId);
  if (!clockTrusted ||
      copy == null ||
      copy.needsRefresh ||
      !serverNow.add(margin).isBefore(copy.validUntil)) {
    if (own != null) {
      return OfflineDecision(
          verdict: ScanVerdict.refused,
          reason: RefusalReason.alreadyUsed,
          wireReason: 'already_used',
          ownAt: own);
    }
    return const OfflineDecision(
        verdict: ScanVerdict.needsDecision,
        wireReason: 'copy_expired',
        yellow: YellowWhy.copyExpired);
  }
  if (copy.session.status == 'cancelled') {
    return const OfflineDecision(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.cancelled,
        wireReason: 'cancelled');
  }
  final stored = copy.tickets[ticketId];
  if (stored == null) {
    return const OfflineDecision(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.unknown,
        wireReason: 'not_found');
  }
  final ticket = own == null
      ? stored
      : stored.copyWith(
          enteredAt: stored.enteredAt ?? own,
          inside: true,
          firstEntry: stored.firstEntry ?? FirstEntry(at: own),
        );
  OfflineDecision refuse(RefusalReason r, String wire, {DateTime? opensAt}) =>
      OfflineDecision(
          verdict: ScanVerdict.refused,
          reason: r,
          wireReason: wire,
          ticket: ticket,
          opensAt: opensAt);
  if (ticket.state == 'refunded') {
    return refuse(RefusalReason.refunded, 'refunded');
  }
  if (ticket.state == 'cancelled') {
    return refuse(RefusalReason.cancelled, 'cancelled');
  }
  if (ticket.usedWith(exitEnabled: copy.session.exitEnabled)) {
    return refuse(RefusalReason.alreadyUsed, 'already_used');
  }
  final doors = copy.session.doorsOpenAt ??
      copy.session.startAt?.subtract(const Duration(hours: 1));
  if (doors != null && serverNow.subtract(margin).isBefore(doors)) {
    return refuse(RefusalReason.gateNotOpen, 'doors_not_open', opensAt: doors);
  }
  return OfflineDecision(
      verdict: ScanVerdict.admitted, ticket: ticket, wireReason: null);
}

/// What the scan screen shows for [d].
ScanResult resultOf(
  OfflineDecision d,
  SessionCopy? copy, {
  required String code,
  required String scanId,
}) {
  final t = d.ticket;
  Guest? guest;
  if (t != null) {
    guest = Guest(
      ticketId: t.ticketId,
      code: code,
      orderNo: t.orderNumber ?? '',
      name: t.holderName ?? '',
      category: (t.tierId == null ? null : copy?.categories[t.tierId]) ?? '',
      seat: t.seat,
      vip: t.vip,
      message: t.message,
    );
  }
  final fe = t?.firstEntry;
  return ScanResult(
    verdict: d.verdict,
    reason: d.verdict == ScanVerdict.refused ? d.reason : null,
    guest: guest,
    code: code,
    refundedAt: d.reason == RefusalReason.refunded ? t?.refundedAt : null,
    enteredAt: d.reason == RefusalReason.alreadyUsed
        ? (fe?.at ?? t?.enteredAt ?? d.ownAt)
        : null,
    enteredGate: d.reason == RefusalReason.alreadyUsed ? fe?.gate : null,
    enteredBy:
        d.reason == RefusalReason.alreadyUsed ? fe?.controllerName : null,
    opensAt: d.opensAt,
    scanId: scanId,
    ticketNumber: t == null || t.number.isEmpty ? null : t.number,
    decidedByPhone: true,
  );
}
