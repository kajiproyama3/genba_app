// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

Future<bool> downloadFileOnWeb({
  required String url,
  required String fileName,
  String? ext,
}) async {
  try {
    final response = await html.HttpRequest.request(
      url,
      responseType: 'arraybuffer',
    );
    final buffer = response.response;
    if (buffer is ByteBuffer) {
      final bytes = Uint8List.view(buffer);
      final mimeType = ext == '.pdf'
          ? 'application/octet-stream'
          : (response.getResponseHeader('content-type') ??
              'application/octet-stream');
      final blob = html.Blob([bytes], mimeType);
      final objectUrl = html.Url.createObjectUrlFromBlob(blob);
      final anchor = html.AnchorElement(href: objectUrl)
        ..setAttribute('download', fileName)
        ..style.display = 'none';
      html.document.body?.children.add(anchor);
      anchor.click();
      anchor.remove();
      html.Url.revokeObjectUrl(objectUrl);
      return true;
    }
  } catch (_) {}
  return false;
}