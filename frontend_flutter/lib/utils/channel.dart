import 'dart:async';
import 'dart:collection';

class Channel<T> {
  final Queue<T> _queue;

  final int size;

  Channel(this.size) : _queue = Queue<T>();

  Completer? _releaseCompleter;

  Completer? _pushCompleter;

  var currentSize = 0;

  var isClosed = false;

  Future<void> push(T item) async {
    while (currentSize >= size && !isClosed) {
      _releaseCompleter ??= Completer();
      await _releaseCompleter!.future;
    }
    if (isClosed) {
      return;
    }
    _queue.addLast(item);
    currentSize++;
    final pushCompleter = _pushCompleter;
    _pushCompleter = null;
    if (pushCompleter != null && !pushCompleter.isCompleted) {
      pushCompleter.complete();
    }
  }

  Future<T?> pop() async {
    while (_queue.isEmpty) {
      if (isClosed) {
        return null;
      }
      _pushCompleter ??= Completer();
      await _pushCompleter!.future;
    }
    var item = _queue.removeFirst();
    currentSize--;
    if (_releaseCompleter != null && currentSize < size) {
      final releaseCompleter = _releaseCompleter!;
      _releaseCompleter = null;
      if (!releaseCompleter.isCompleted) {
        releaseCompleter.complete();
      }
    }
    return item;
  }

  void close() {
    if (isClosed) {
      return;
    }
    isClosed = true;
    final pushCompleter = _pushCompleter;
    _pushCompleter = null;
    if (pushCompleter != null && !pushCompleter.isCompleted) {
      pushCompleter.complete();
    }
    final releaseCompleter = _releaseCompleter;
    _releaseCompleter = null;
    if (releaseCompleter != null && !releaseCompleter.isCompleted) {
      releaseCompleter.complete();
    }
  }
}
