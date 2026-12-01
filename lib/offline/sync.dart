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
      : serverTime = DateTime.tryParse('${j['server_time']}'),
        validUntil = requireTime(j, 'valid_until'),
        namesEraseAt = j['names_erase_at'] is String
            ? DateTime.tryParse(j['names_erase_at'] as String)
            : null,
        namesIncluded = j['names_included'] == true;
  final DateTime? serverTime;
  final DateTime validUntil;
  final DateTime? namesEraseAt;
  final bool namesIncluded;
}

class CopyDownloader {
  CopyDownloader(this.client, {this.pageLimit = 1000, this.changesLimit = 500});

  final ApiClient client;
  final int pageLimit;
  final int changesLimit;

  static String basePath(String sessionId) =>
      '/v1/scanner-app/sessions/${Uri.encodeComponent(sessionId)}';

  Future<Map<String, dynamic>> _get(String org, String path) async {
    final res = await client.authedResponse('GET', path,
        orgId: org, headers: const {'Accept-Encoding': 'gzip'});
    return decodeCopyBody(res);
  }

  /// Every page of the copy, then the changes after its cursor. The copy is
  /// ready after the first answer of the changes route (G.9). [onServerTime]
  /// hears every `server_time`.
  Future<SessionCopy> download(
    String org,
    String sessionId, {
    void Function(DateTime serverTime)? onServerTime,
  }) async {
    SessionCopy? copy;
    String? token;
    do {
      final q = <String, String>{
        'limit': '$pageLimit',
        if (token != null) 'page_token': token,
      };
      final j = await _get(
          org, '${basePath(sessionId)}/copy?${Uri(queryParameters: q).query}');
      final terms = CopyTerms.from(j);
      if (terms.serverTime != null) onServerTime?.call(terms.serverTime!);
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
        copy.setSamples([
          for (final s in (j['samples'] as List? ?? const []))
            if (s is String) s
        ]);
      } else {
        copy.validUntil = terms.validUntil;
        copy.namesEraseAt = terms.namesEraseAt;
        copy.namesIncluded = terms.namesIncluded;
      }
      _applyTickets(copy, j['tickets']);
      final next = j['next_page_token'];
      token = next is String && next.isNotEmpty ? next : null;
    } while (token != null);
    await _changes(org, copy, onServerTime: onServerTime);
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
    await _changes(org, copy, onServerTime: onServerTime);
    return copy;
  }

  Future<int> _changes(
    String org,
    SessionCopy copy, {
    void Function(DateTime serverTime)? onServerTime,
  }) async {
    var changed = 0;
    while (true) {
      final q = Uri(queryParameters: {
        'after': copy.cursor,
        'limit': '$changesLimit',
      }).query;
      final j = await _get(org, '${basePath(copy.sessionId)}/changes?$q');
      final terms = CopyTerms.from(j);
      if (terms.serverTime != null) onServerTime?.call(terms.serverTime!);
      final cursor = requireString(j, 'cursor');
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
      changed += _applyTickets(copy, j['tickets']);
      final removed = j['removed_ticket_ids'];
      if (removed is List) {
        for (final id in removed) {
          if (id is String) {
            copy.remove(id);
            changed++;
          }
        }
      }
      final samples = j['samples'];
      if (samples is List) {
        copy.setSamples([
          for (final s in samples)
            if (s is String) s
        ]);
      }
      if (j['has_more'] != true) return changed;
    }
  }

  /// A record that cannot be read is left out: its codes then answer yellow,
  /// never a wrong green.
  int _applyTickets(SessionCopy copy, Object? list) {
    var n = 0;
    if (list is! List) return 0;
    for (final t in list) {
      if (t is! Map) continue;
      try {
        copy.upsert(CopyTicket.fromJson(t.cast<String, dynamic>()));
        n++;
      } on FormatException {
        // skip this one
      }
    }
    return n;
  }
}
