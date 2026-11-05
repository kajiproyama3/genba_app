import 'web_speech_stub.dart'
    if (dart.library.js_interop) 'web_speech_web.dart';

class WebSpeechHelper {
  static void startListening({
    required Function(String) onResult,
    Function()? onEnd,
    required Function onError,
  }) {
    startWebSpeechRecognitionImpl(
      onResult: onResult,
      onEnd: onEnd,
      onError: onError,
    );
  }

  static void stopListening() {
    stopWebSpeechRecognitionImpl();
  }

  static void start({
    required Function(String) onResult,
    Function()? onEnd,
    required Function onError,
  }) {
    startListening(onResult: onResult, onEnd: onEnd, onError: onError);
  }

  static void stop() {
    stopListening();
  }
}