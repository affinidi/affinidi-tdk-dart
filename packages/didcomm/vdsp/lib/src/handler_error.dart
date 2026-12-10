/// Hands an error raised while handling one incoming message to [onError].
///
/// [onError] may take the error alone or the error and its stack trace, as
/// with `Stream.listen`. Without an [onError] the message is dropped. Either
/// way the error does not escape the handler, so one malformed message cannot
/// stop the listener or end the process.
void reportHandlerError(
  Function? onError,
  Object error,
  StackTrace stackTrace,
) {
  if (onError is void Function(Object, StackTrace)) {
    onError(error, stackTrace);
  } else if (onError is void Function(Object)) {
    onError(error);
  }
}
