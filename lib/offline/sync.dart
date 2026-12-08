/// Getting a session's copy and its changes from the server (spec 69, G.3,
/// G.5). Network only: nothing is stored here.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../api/token_store.dart';
import 'copy.dart';

const kInvalidCursor = 'scanner_app.invalid_cursor';
const kCopyStale = 'scanner_app.copy_stale';

/// The body of [res], gunzipped when it came compressed (G.7). A client that
/// already unpacked it hands over plain JSON, which never starts with the
/// gzip bytes.
Map<String, dynamic> decodeCopyBody(http.Response res) {
  final raw = res.bodyBytes;
  try {
    final bytes = raw.length > 2 && raw[0] == 0x1f && raw[1] == 0x8b
        ? gzip.decode(raw)
        : raw;
    final v = jsonDecode(utf8.decode(bytes));
    if (v is! Map) throw const FormatException('not an object');
    return v.cast<String, dynamic>();
  } on FormatException catch (e) {
    throw BadResponseException(e.message);
  } on IOException catch (e) {
    throw BadResponseException('$e');
  }
}

/// What one answer of the copy or changes route carries besides tickets.
class CopyTerms {
  CopyTerms.from(Map<String, dynamic> j)
      : serverTime = _wireTime(j['server_time']) ??
            (throw const FormatException('invalid server_time')),
        validUntil = _wireTime(j['valid_until']) ??
            (throw const FormatException('invalid valid_until')),
        namesEraseAt = _namesDeadline(j),
        _namesIncluded = j['names_included'] == true;
  final DateTime serverTime;
  final DateTime validUntil;
  final DateTime? namesEraseAt;
  final bool _namesIncluded;
  bool get namesIncluded => _namesIncluded && namesEraseAt != null;

  static DateTime? _namesDeadline(Map<String, dynamic> body) {
    final at = _wireTime(body['names_erase_at']);
    final session = body['session'];
    final end = session is Map ? _wireTime(session['end_at']) : null;
    return at != null &&
            end != null &&
            !at.isAfter(end.add(const Duration(hours: 2)))
        ? at
        : null;
  }
}

class CopyDownloader {
  CopyDownloader(this.client, {this.pageLimit = 1000, this.changesLimit = 500});

  final ApiClient client;
  final int pageLimit;
  final int changesLimit;

  static String basePath(String sessionId) =>
      '/v1/scanner-app/sessions/${Uri.encodeComponent(sessionId)}';

  Future<({Map<String, dynamic> body, CopyTerms terms})> _get(
      String org, String pairing, String sessionId, String path) async {
    if (client.state.orgs[org]?.pairingId != pairing) {
      throw NotPairedException(org);
    }
    final res = await client.authedResponse('GET', path,
        orgId: org, headers: const {'Accept-Encoding': 'gzip'});
    if (client.state.orgs[org]?.pairingId != pairing) {
      throw NotPairedException(org);
    }
    final body = decodeCopyBody(res);
    try {
      final terms = CopyTerms.from(body);
      if (body['session_id'] != sessionId ||
          requireString(body, 'cursor').trim().isEmpty ||
          terms.validUntil
              .isAfter(terms.serverTime.add(const Duration(hours: 12))) ||
          body['names_included'] is! bool) {
        throw const FormatException('invalid copy metadata');
      }
      final session = body['session'];
      if (session is! Map ||
          !const {'scheduled', 'completed', 'cancelled'}
              .contains(session['status']) ||
          session['exit_enabled'] is! bool ||
          _wireTime(session['start_at']) == null ||
          _wireTime(session['end_at']) == null ||
          !session.containsKey('doors_open_at') ||
          !_validTime(session['doors_open_at']) ||
          body['categories'] is! List) {
        throw const FormatException('invalid copy session');
      }
      return (body: body, terms: terms);
    } on FormatException catch (error) {
      throw BadResponseException(error.message);
    }
  }

  static bool _validTime(Object? value) =>
      value == null || _wireTime(value) != null;

  String _pairing(String org) =>
      client.state.orgs[org]?.pairingId ?? (throw NotPairedException(org));

  /// Every page of the copy, then the changes after its cursor. The copy is
  /// ready after every page is checked, including the changes route (G.9).
  Future<SessionCopy> download(
    String org,
    String sessionId, {
    void Function(DateTime serverTime)? onServerTime,
  }) async {
    final pairing = _pairing(org);
    SessionCopy? copy;
    String? token;
    final tokens = <String>{};
    do {
      final q = <String, String>{
        'limit': '$pageLimit',
        if (token != null) 'page_token': token,
      };
      final (body: j, :terms) = await _get(org, pairing, sessionId,
          '${basePath(sessionId)}/copy?${Uri(queryParameters: q).query}');
      final samples = _strings(j['samples']);
      if (copy == null) {
        copy = SessionCopy(
          sessionId: sessionId,
          cursor: requireString(j, 'cursor'),
          validUntil: terms.validUntil,
          namesEraseAt: terms.namesEraseAt,
          namesIncluded: terms.namesIncluded,
          session: CopySessionInfo.fromJson(j['session']),
          categories: parseCategories(j['categories']),
        );
        copy.setSamples(samples);
      } else {
        if (j['cursor'] != copy.cursor) {
          throw const BadResponseException('copy cursor changed between pages');
        }
        copy.validUntil = terms.validUntil;
        copy.namesEraseAt = terms.namesEraseAt;
        copy.namesIncluded = terms.namesIncluded;
      }
      _applyTickets(copy, j['tickets']);
      if (!copy.namesIncluded) copy.eraseNames();
      final next = j['next_page_token'];
      if (!j.containsKey('next_page_token') ||
          next != null &&
              (next is! String || next.trim().isEmpty || !tokens.add(next))) {
        throw const BadResponseException('invalid copy page token');
      }
      token = next as String?;
    } while (token != null);
    final serverTime = await _changes(org, pairing, copy);
    onServerTime?.call(serverTime);
    return copy;
  }

  /// Asks for changes after the cursor of [base] until the server has no
  /// more, and returns them applied to a NEW copy. [base] is never touched:
  /// when any page fails, the caller keeps [base] exactly as it was, never a
  /// copy with half of the answer in it.
  Future<SessionCopy> fetchChanges(
    String org,
    SessionCopy base, {
    void Function(DateTime serverTime)? onServerTime,
  }) async {
    final copy = base.clone();
    final serverTime = await _changes(org, _pairing(org), copy);
    onServerTime?.call(serverTime);
    return copy;
  }

  Future<DateTime> _changes(
    String org,
    String pairing,
    SessionCopy copy,
  ) async {
    final seenCursors = {copy.cursor};
    while (true) {
      final q = Uri(queryParameters: {
        'after': copy.cursor,
        'limit': '$changesLimit',
      }).query;
      final (body: j, :terms) = await _get(org, pairing, copy.sessionId,
          '${basePath(copy.sessionId)}/changes?$q');
      final cursor = requireString(j, 'cursor');
      final more = j['has_more'];
      final advances = seenCursors.add(cursor);
      final tickets = j['tickets'];
      final removed = _strings(j['removed_ticket_ids']);
      final samples = j['samples'];
      final unchanged = tickets is List &&
          tickets.isEmpty &&
          removed.isEmpty &&
          samples == null;
      if (more is! bool ||
          !advances && (more || cursor != copy.cursor || !unchanged)) {
        throw const BadResponseException('invalid changes cursor');
      }
      copy
        ..validUntil = terms.validUntil
        ..namesEraseAt = terms.namesEraseAt
        ..namesIncluded = terms.namesIncluded
        ..cursor = cursor;
      if (j['session'] is Map) {
        copy.session = CopySessionInfo.fromJson(j['session']);
      }
      if (j['categories'] is List) {
        copy.categories = parseCategories(j['categories']);
      }
      _applyTickets(copy, tickets);
      for (final id in removed) {
        copy.remove(id);
      }
      if (!j.containsKey('samples')) {
        throw const BadResponseException('missing changes samples');
      }
      if (samples != null) copy.setSamples(_strings(samples));
      if (!copy.namesIncluded) copy.eraseNames();
      if (!more) return terms.serverTime;
    }
  }

  List<String> _strings(Object? list) {
    if (list is! List ||
        list.any((entry) => entry is! String || entry.trim().isEmpty)) {
      throw const BadResponseException('invalid copy list');
    }
    return list.cast<String>();
  }

  /// Wire validation does not change how older sealed copies are read.
  void _applyTickets(SessionCopy copy, Object? list) {
    if (list is! List) throw const BadResponseException('invalid ticket list');
    for (final t in list) {
      if (t is! Map ||
          t['ticket_id'] is! String ||
          (t['ticket_id'] as String).isEmpty ||
          !const {'active', 'refunded', 'cancelled'}.contains(t['state']) ||
          t['inside'] is! bool ||
          !t.containsKey('entered_at') ||
          !_validTime(t['entered_at'])) {
        throw const BadResponseException('invalid ticket in copy');
      }
      final codes = t['codes'];
      if (codes is! List ||
          codes.any((code) =>
              code is! Map ||
              code['code'] is! String ||
              (code['code'] as String).isEmpty ||
              code['revoked'] is! bool ||
              !const {'barcode', 'qr', 'human', 'number'}
                  .contains(code['source']))) {
        throw const BadResponseException('invalid ticket codes in copy');
      }
      copy.upsert(CopyTicket.fromJson(t.cast<String, dynamic>()));
    }
  }
}

final _rfc3339 = RegExp(
    r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$');

DateTime? _wireTime(Object? value) {
  if (value is! String || !_rfc3339.hasMatch(value)) return null;
  final date = DateTime.tryParse(value.substring(0, 10));
  if (date == null ||
      date.month != int.parse(value.substring(5, 7)) ||
      date.day != int.parse(value.substring(8, 10)) ||
      int.parse(value.substring(11, 13)) > 23 ||
      int.parse(value.substring(14, 16)) > 59 ||
      int.parse(value.substring(17, 19)) > 59) {
    return null;
  }
  if (!value.endsWith('Z') &&
      (int.parse(value.substring(value.length - 5, value.length - 3)) > 23 ||
          int.parse(value.substring(value.length - 2)) > 59)) {
    return null;
  }
  return DateTime.tryParse(value);
}
