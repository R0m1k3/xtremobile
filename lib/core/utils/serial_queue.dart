/// Runs heavy jobs one after the other, in the order they were asked for.
/// A job that fails does not stop the next ones.
class SerialQueue {
  Future<void> _last = Future.value();

  Future<T> add<T>(Future<T> Function() job) {
    final run = _last.then((_) => job());
    _last = run.then<void>((_) {}, onError: (_) {});
    return run;
  }
}
