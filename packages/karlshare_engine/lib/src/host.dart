import 'dart:async';
import 'dart:isolate';

import 'engine.dart';
import 'model.dart';

/// Runs an [Engine] in its own isolate, so that nothing the app draws can slow
/// a transfer down, and nothing the engine does can make the app stutter.
class EngineHost {
  EngineHost._(this._commands, this._events, this._fromEngine);

  final SendPort _commands;
  final StreamController<EngineEvent> _events;
  final ReceivePort _fromEngine;

  /// Nothing is lost before the first listener.
  Stream<EngineEvent> get events => _events.stream;

  void send(EngineCommand c) => _commands.send(c);

  static Future<EngineHost> start(EngineConfig config) async {
    final port = ReceivePort();
    final events = StreamController<EngineEvent>();
    final ready = Completer<SendPort>();
    port.listen((m) {
      switch (m) {
        case SendPort():
          ready.complete(m);
        case EngineEvent():
          events.add(m);
        case [final String error, final String? stack]:
          // Uncaught in the engine's isolate.
          if (!ready.isCompleted) {
            ready.completeError(StateError(error));
          } else {
            events.add(EngineFault(Problem.internal, '$error\n$stack'));
          }
        case null:
          if (!ready.isCompleted) {
            ready.completeError(StateError('engine ended'));
          }
      }
    });
    await Isolate.spawn(
      _run,
      (config, port.sendPort),
      debugName: 'karlshare-engine',
      onError: port.sendPort,
      onExit: port.sendPort,
      errorsAreFatal: false,
    );
    return EngineHost._(await ready.future, events, port);
  }

  static Future<void> _run((EngineConfig, SendPort) args) async {
    final (config, out) = args;
    final inbox = ReceivePort();
    final engine = await Engine.start(config, out.send);
    inbox.listen((m) async {
      if (m is EngineCommand) return engine.handle(m);
      await engine.stop();
      inbox.close();
      (m as SendPort).send(null);
    });
    out.send(inbox.sendPort);
  }

  Future<void> stop() async {
    final done = ReceivePort();
    _commands.send(done.sendPort);
    await done.first.timeout(const Duration(seconds: 5), onTimeout: () {});
    done.close();
    _fromEngine.close();
    await _events.close();
  }
}
