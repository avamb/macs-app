/// The session summary built on the phone from the offline copy (spec 69,
/// G.9): no server route is asked for it, so it works without a connection.
library;

import '../domain/models.dart';
import '../offline/engine.dart' show GuestCopyView;

/// How many latest entries the summary lists.
const kSummaryRecent = 20;

/// Counts the copy the way the scan screen does (every ticket of the copy is
/// in the total, a ticket with a first pass is entered), with this phone's
/// own entries already on top ([GuestCopyView] carries them).
SessionSummary summaryFromCopy(GuestCopyView view,
    {int recent = kSummaryRecent}) {
  var entered = 0;
  final visits = {for (final v in VisitStatus.values) v: 0};
  final cats = <String, ({int entered, int total})>{};
  final gates = <String, int>{};
  final latest = <RecentScan>[];
  for (final g in view.tickets) {
    final t = g.ticket;
    final at = t.firstEntry?.at ?? t.enteredAt;
    final isIn = t.enteredAt != null || t.inside;
    final status = switch (t.state) {
      'refunded' => VisitStatus.refunded,
      'cancelled' => VisitStatus.cancelled,
      _ => !isIn
          ? VisitStatus.notEntered
          : view.exitEnabled && !t.inside
              ? VisitStatus.exited
              : VisitStatus.inside,
    };
    visits[status] = visits[status]! + 1;
    if (t.state != 'active') continue;
    final c = cats[g.category] ?? (entered: 0, total: 0);
    cats[g.category] =
        (entered: c.entered + (isIn ? 1 : 0), total: c.total + 1);
    if (!isIn) continue;
    entered++;
    final gate = (t.firstEntry?.gate ?? '').trim();
    gates[gate] = (gates[gate] ?? 0) + 1;
    if (at != null) {
      latest.add(RecentScan(
        at: at,
        guestName: view.namesIncluded ? (t.holderName ?? '') : '',
        verdict: ScanVerdict.admitted,
        gate: gate,
        ticketNumber: t.number,
      ));
    }
  }
  for (final s in view.strayEntries) {
    latest.add(RecentScan(
        at: s.at,
        guestName: '',
        verdict: ScanVerdict.admitted,
        gate: '',
        ticketNumber: s.code));
  }
  latest.sort((a, b) {
    final c = b.at.compareTo(a.at);
    return c != 0 ? c : a.ticketNumber.compareTo(b.ticketNumber);
  });
  // a name first, the rows without a category last
  final catKeys = cats.keys.toList()
    ..sort((a, b) {
      if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
  final gateKeys = gates.keys.toList()
    ..sort((a, b) {
      if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
  return SessionSummary(
    entered: entered,
    visits: visits,
    total: view.tickets.length -
        visits[VisitStatus.cancelled]! -
        visits[VisitStatus.refunded]!,
    byCategory: [
      for (final k in catKeys)
        SummaryRow(label: k, entered: cats[k]!.entered, total: cats[k]!.total),
    ],
    byGate: [for (final k in gateKeys) GateCount(label: k, entered: gates[k]!)],
    recent: latest.take(recent).toList(),
    updatedAt: view.syncedAt,
    namesIncluded: view.namesIncluded,
  );
}
