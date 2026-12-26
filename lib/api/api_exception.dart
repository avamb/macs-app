/// Errors of the Arena API, typed so screens never show a raw message.
library;

/// The server answered with its JSON error envelope
/// `{"error":{"code":"...","message":"..."}}`.
class ApiException implements Exception {
  const ApiException({
    required this.status,
    required this.code,
    this.message = '',
    this.retryAfter,
  });

  final int status;
  final String code;
  final String message;

  /// From the `Retry-After` header, when the server sent one.
  final Duration? retryAfter;

  bool get isUnconfirmed => code.isEmpty || code == 'unknown';

  bool get isServerError => status >= 500;

  @override
  String toString() => 'ApiException($status $code)';
}

/// The request never got an answer (no connection, timeout, DNS).
/// Tokens are never erased because of this.
class NetworkException implements Exception {
  const NetworkException([this.cause]);
  final Object? cause;

  @override
  String toString() => 'NetworkException($cause)';
}

/// The server no longer accepts this device for [orgId]: its tokens were
/// erased and the app must show the pairing screen with the reason.
class DeviceRevokedException implements Exception {
  const DeviceRevokedException(this.orgId);
  final String orgId;

  @override
  String toString() => 'DeviceRevokedException($orgId)';
}

const kDeviceRevokedCode = 'scanner_app.device_revoked';
const kCodeNotFound = 'scanner_app.code_not_found';
const kPassFull = 'scanner_app.pass_full';
const kTooManyAttempts = 'scanner_app.too_many_attempts';
