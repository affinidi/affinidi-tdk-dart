import 'dart:async';
import 'dart:developer' as developer;

// A copy of packages/didcomm/vdsp/lib/src/handler_error.dart. Keep the two
// in step: `implementation_imports` rules out sharing one through `src/`.

/// The name under which a dropped message is logged.
const handlerLogName = 'affinidi_tdk_vdip';

/// Runs an application [callback] for one incoming message and waits for it,
/// so that an error it throws, before or after an `await`, reaches
/// [reportHandlerError] as an error of the application's own code.
///
/// Build the callback's arguments before calling this, so that an error in
/// the incoming message is not taken for an error in the callback.
Future<void> runCallback(FutureOr<void> Function() callback) async {
  try {
    await callback();
  } catch (error, stackTrace) {
    throw _CallbackError(error, stackTrace);
  }
}

/// Hands an error raised while handling one incoming message to [onError].
///
/// [onError] may take the error alone or the error and its stack trace, as
/// with `Stream.listen`. The listener keeps running either way.
///
/// Without an [onError]:
/// - an error in the incoming message drops the message and is logged with
///   `dart:developer` under [handlerLogName], so a malformed message from a
///   peer cannot stop the listener or end the process;
/// - an error thrown by an application callback is reported to the current
///   zone as uncaught, as it would be if the callback were called directly.
///
/// An error thrown by [onError] itself is reported to the current zone, as
/// `Stream.listen` does.
void reportHandlerError(
  Function? onError,
  Object error,
  StackTrace stackTrace,
) {
  if (error is _CallbackError) {
    _report(onError, error.error, error.stackTrace, fromCallback: true);
  } else {
    _report(onError, error, stackTrace, fromCallback: false);
  }
}

void _report(
  Function? onError,
  Object error,
  StackTrace stackTrace, {
  required bool fromCallback,
}) {
  try {
    if (onError is void Function(Object, StackTrace)) {
      onError(error, stackTrace);
      return;
    }
    if (onError is void Function(Object)) {
      onError(error);
      return;
    }
  } catch (onErrorError, onErrorStackTrace) {
    Zone.current.handleUncaughtError(onErrorError, onErrorStackTrace);
    return;
  }
  if (fromCallback) {
    Zone.current.handleUncaughtError(error, stackTrace);
  } else {
    developer.log(
      'Dropped an incoming message that could not be handled.',
      name: handlerLogName,
      level: 900,
      error: error,
      stackTrace: stackTrace,
    );
  }
}

/// An error thrown by an application callback, kept apart from an error in
/// the incoming message.
class _CallbackError implements Exception {
  _CallbackError(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}
