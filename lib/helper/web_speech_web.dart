import 'dart:js_interop';
import 'package:web/web.dart' as web;

JSFunction? _currentEventListener;

void startWebSpeechRecognitionImpl({
  required Function(String) onResult,
  Function()? onEnd,
  required Function onError,
}) {
  // 既存のイベントリスナーがあれば解除
  if (_currentEventListener != null) {
    web.window.removeEventListener('speech_result', _currentEventListener);
  }

  // JS側で音声認識を開始（確定された結果のみを取得）
  final script = web.HTMLScriptElement()
    ..text = '''
      (function() {
        try {
          var Speech = window.SpeechRecognition || window.webkitSpeechRecognition;
          if (!Speech) {
            console.error('SpeechRecognition is not supported');
            return;
          }

          if (window._globalSpeechRec) {
            try { window._globalSpeechRec.stop(); } catch(e){}
          }

          var rec = new Speech();
          rec.lang = 'ja-JP';
          rec.continuous = false; // 単発録音にして重複を防ぐ
          rec.interimResults = false; // 確定した結果のみを取得

          rec.onresult = function(event) {
            var transcript = '';
            for (var i = event.resultIndex; i < event.results.length; i++) {
              if (event.results[i].isFinal) {
                transcript += event.results[i][0].transcript;
              }
            }
            if (transcript.length > 0) {
              var evt = new CustomEvent('speech_result', { detail: transcript });
              window.dispatchEvent(evt);
            }
          };

          rec.onerror = function(e) {
            console.error('Speech Error:', e);
          };

          window._globalSpeechRec = rec;
          rec.start();
        } catch (err) {
          console.error('Speech Init Exception:', err);
        }
      })();
    ''';

  web.document.body?.appendChild(script);
  script.remove();

  // イベントリスナーを定義
  _currentEventListener = ((web.Event event) {
    final customEvent = event as web.CustomEvent;
    final detail = customEvent.detail;
    if (detail != null) {
      onResult((detail as JSString).toDart);
    }
  }).toJS;

  web.window.addEventListener('speech_result', _currentEventListener);
}

void stopWebSpeechRecognitionImpl() {
  if (_currentEventListener != null) {
    web.window.removeEventListener('speech_result', _currentEventListener);
    _currentEventListener = null;
  }

  final script = web.HTMLScriptElement()
    ..text = '''
      if (window._globalSpeechRec) {
        try { window._globalSpeechRec.stop(); } catch(e){}
        window._globalSpeechRec = null;
      }
    ''';

  web.document.body?.appendChild(script);
  script.remove();
}