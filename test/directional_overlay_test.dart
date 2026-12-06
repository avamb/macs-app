import 'package:arenasoldout_macs/offline/directional_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DirectionalFact fact(String id, int seq, DirectionalFactKind kind,
          {String generation = 'g1', String ticket = 't1'}) =>
      DirectionalFact(
          scanId: id,
          ticketId: ticket,
          sequence: seq,
          generation: generation,
          kind: kind);
  test('ordered entry exit re-entry and exact replay', () {
    final entry = fact('a', 1, DirectionalFactKind.entry);
    final exit = fact('b', 2, DirectionalFactKind.exit);
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [exit, entry, entry]),
        isFalse);
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [entry, exit, fact('c', 3, DirectionalFactKind.entry)]),
        isTrue);
  });
  test('generation mismatch and conflicting identities fail closed', () {
    final entry = fact('a', 1, DirectionalFactKind.entry);
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [fact('x', 2, DirectionalFactKind.exit, generation: 'g2')]),
        isNull);
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [entry, fact('a', 1, DirectionalFactKind.exit)]),
        isNull);
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [entry, fact('b', 1, DirectionalFactKind.exit)]),
        isNull);
  });
  test('impossible consecutive actions are ambiguous', () {
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't1',
            facts: [fact('a', 1, DirectionalFactKind.exit)]),
        isNull);
    expect(
        directionalInside(
            baseInside: true,
            generation: 'g1',
            ticketId: 't1',
            facts: [fact('a', 1, DirectionalFactKind.entry)]),
        isNull);
  });
  test('serialization validates all fields and ignores other tickets', () {
    final e = fact('a', 1, DirectionalFactKind.entry);
    final roundTrip = DirectionalFact.fromJson(e.toJson());
    expect(roundTrip.scanId, 'a');
    expect(
        directionalInside(
            baseInside: false,
            generation: 'g1',
            ticketId: 't2',
            facts: [roundTrip]),
        isFalse);
    expect(() => DirectionalFact.fromJson({...e.toJson(), 'sequence': -1}),
        throwsFormatException);
    expect(() => DirectionalFact.fromJson({...e.toJson(), 'kind': 'other'}),
        throwsFormatException);
  });
}
