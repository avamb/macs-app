/// Reading a pairing code from what a person typed or pasted, or from a link
/// (spec 69, appendix A.1).
library;

import 'api_client.dart' show kApiBaseUrl;

/// The 31 characters a code is made of: no `0 O 1 I L`.
const kPairCodeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const kPairCodeLength = 8;
const kPairPath = '/scan/pair';

/// The host a pairing link must name: the API this build talks to.
String get kPairLinkHost => Uri.parse(kApiBaseUrl).host.toLowerCase();

/// `ABCD-2345` and ` abcd 2345 ` both give `ABCD2345`. Only spaces and
/// dashes are dropped; whether the result is a code is [isValidPairCode].
String normalizePairCode(String input) =>
    input.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

/// Exactly 8 characters of [kPairCodeAlphabet] (after [normalizePairCode]).
bool isValidPairCode(String code) =>
    code.length == kPairCodeLength &&
    code.split('').every(kPairCodeAlphabet.contains);

/// The code of a pairing link, or null when [uri] is not one:
/// only `https://<API host>/scan/pair#<code>` with a valid code is accepted.
/// Another scheme (the old `arenasoldout://`), another host, another path or
/// a code in the query string is refused.
String? pairCodeFromUri(Uri uri, {String? host}) {
  if (uri.scheme.toLowerCase() != 'https' ||
      uri.hasQuery ||
      uri.userInfo.isNotEmpty) return null;
  if (uri.host.toLowerCase() != (host ?? kPairLinkHost).toLowerCase()) {
    return null;
  }
  if (uri.hasPort && uri.port != 443) return null;
  final path = uri.path.endsWith('/') && uri.path.length > 1
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  if (path != kPairPath) return null;
  try {
    final code = normalizePairCode(Uri.decodeComponent(uri.fragment));
    return isValidPairCode(code) ? code : null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// What a person typed or pasted into the field: a bare code, or a whole
/// pairing link. Null when it cannot be a code, so nothing is sent.
String? parsePairInput(String input, {String? host}) {
  final s = input.trim();
  if (s.isEmpty) return null;
  if (s.contains('://')) {
    final uri = Uri.tryParse(s);
    return uri == null ? null : pairCodeFromUri(uri, host: host);
  }
  final code = normalizePairCode(s);
  return isValidPairCode(code) ? code : null;
}
