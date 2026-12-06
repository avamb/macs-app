/// Pure directional state for a single verified copy generation.
///
/// This model is not connected to scanning. Callers must persist each fact
/// with its queue record before using it, and obtain [generation] from a
/// server-authenticated copy contract before enabling offline exits.
/// A generation alone does not establish a snapshot watermark: integration
/// must prove which local facts are already represented in [baseInside].
library;

enum DirectionalFactKind { entry, exit }

class DirectionalFact {
  const DirectionalFact({
    required this.scanId,
    required this.ticketId,
    required this.sequence,
    required this.generation,
    required this.kind,
  });

  factory DirectionalFact.fromJson(Map<String, dynamic> json) {
    final scanId = json['scan_id'];
    final ticketId = json['ticket_id'];
    final sequence = json['sequence'];
    final generation = json['generation'];
    final kind = json['kind'];
    if (scanId is! String ||
        scanId.isEmpty ||
        ticketId is! String ||
        ticketId.isEmpty ||
        sequence is! int ||
        sequence < 0 ||
        generation is! String ||
        generation.isEmpty ||
        (kind != 'entry' && kind != 'exit')) {
      throw const FormatException('invalid directional fact');
    }
    return DirectionalFact(
      scanId: scanId,
      ticketId: ticketId,
      sequence: sequence,
      generation: generation,
      kind: kind == 'entry'
          ? DirectionalFactKind.entry
          : DirectionalFactKind.exit,
    );
  }

  final String scanId;
  final String ticketId;
  final int sequence;
  final String generation;
  final DirectionalFactKind kind;

  Map<String, dynamic> toJson() => {
        'scan_id': scanId,
        'ticket_id': ticketId,
        'sequence': sequence,
        'generation': generation,
        'kind': kind.name,
      };
}

/// Returns the locally projected state or null when the history is
/// ambiguous. A generation mismatch or conflicting duplicate sequence/id
/// must never be treated as permission to admit another person.
bool? directionalInside({
  required bool baseInside,
  required String generation,
  required String ticketId,
  required Iterable<DirectionalFact> facts,
}) {
  if (generation.isEmpty || ticketId.isEmpty) return null;
  final byId = <String, DirectionalFact>{};
  final bySequence = <int, DirectionalFact>{};
  final ordered = <DirectionalFact>[];
  for (final fact in facts) {
    if (fact.generation != generation ||
        fact.sequence < 0 ||
        fact.scanId.isEmpty ||
        fact.ticketId.isEmpty) {
      return null;
    }
    final priorId = byId[fact.scanId];
    if (priorId != null) {
      if (priorId.sequence != fact.sequence ||
          priorId.kind != fact.kind ||
          priorId.ticketId != fact.ticketId) return null;
      continue; // An identical replay is one event, not a second action.
    }
    if (bySequence.containsKey(fact.sequence)) return null;
    byId[fact.scanId] = fact;
    bySequence[fact.sequence] = fact;
    if (fact.ticketId == ticketId) ordered.add(fact);
  }
  ordered.sort((a, b) => a.sequence.compareTo(b.sequence));
  var inside = baseInside;
  for (final fact in ordered) {
    if ((fact.kind == DirectionalFactKind.entry && inside) ||
        (fact.kind == DirectionalFactKind.exit && !inside)) {
      return null;
    }
    inside = fact.kind == DirectionalFactKind.entry;
  }
  return inside;
}
