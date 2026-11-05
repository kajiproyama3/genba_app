import UIKit
import Flutter
import Speech

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    // ★ Implicit Flutter Engine を取得
    let engineBridge = self.flutterEngineBridge

    // ★ Flutter → iOS の通信チャネル（リリースでも確実に動く）
    let channel = FlutterMethodChannel(
      name: "voice_input",
      binaryMessenger: engineBridge.binaryMessenger
    )

    // ★ Flutter からの呼び出しを受け取る
    channel.setMethodCallHandler({ (call: FlutterMethodCall, result: FlutterResult) -> Void in

      if call.method == "startListening" {

        SFSpeechRecognizer.requestAuthorization { authStatus in
          if authStatus != .authorized {
            result("音声認識の権限がありません")
            return
          }

          DispatchQueue.main.async {

            let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
            let request = SFSpeechAudioBufferRecognitionRequest()
            let audioEngine = AVAudioEngine()

            guard let recognizer = recognizer, recognizer.isAvailable else {
              result("音声認識が利用できません")
              return
            }

            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) {
              (buffer, _) in
              request.append(buffer)
            }

            audioEngine.prepare()
            try? audioEngine.start()

            recognizer.recognitionTask(with: request) { (speechResult, error) in
              if let resultText = speechResult?.bestTranscription.formattedString {

                result(resultText)

                audioEngine.stop()
                inputNode.removeTap(onBus: 0)
              }

              if error != nil {
                result("音声認識エラー")
                audioEngine.stop()
                inputNode.removeTap(onBus: 0)
              }
            }
          }
        }
      }
    })

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // ★ Implicit Engine 初期化（必須）
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
