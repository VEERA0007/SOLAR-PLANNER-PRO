/// Web stub for LoopbackAuthReceiver (Web uses the server relay polling flow).
class LoopbackAuthReceiver {
  Future<String> start(String expectedSessionId) async => '';

  Future<Map<String, dynamic>?> get result => Future<Map<String, dynamic>?>.value(null);

  Future<void> close() async {}
}
