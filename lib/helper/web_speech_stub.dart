void startWebSpeechRecognitionImpl({
  required Function(String) onResult,
  Function()? onEnd,
  required Function onError,
}) {
  if (onError is Function(String)) {
    onError('SpeechRecognition is only supported on Web.');
  } else if (onError is Function()) {
    onError();
  }
}

void stopWebSpeechRecognitionImpl() {}