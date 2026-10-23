import 'package:flutter_js/flutter_js.dart';

class QuickJsRuntime {
  JavascriptRuntime? _runtime;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<void> init(String jsScript) async {
    _runtime?.dispose();
    _runtime = getJavascriptRuntime(xhr: false);
    _runtime!.evaluate(jsScript);
    _initialized = true;
  }

  String evalString(String expression) {
    if (_runtime == null) {
      throw StateError('QuickJsRuntime is not initialized');
    }
    final result = _runtime!.evaluate(expression);
    if (result.isError) {
      throw Exception('JS Execution Error: ${result.stringResult}');
    }
    return result.stringResult;
  }

  void dispose() {
    _runtime?.dispose();
    _runtime = null;
    _initialized = false;
  }
}
