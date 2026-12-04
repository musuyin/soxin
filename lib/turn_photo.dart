import 'dart:typed_data';

const maxTurnPhotos = 8;
const maxPhotoBytes = 5 * 1024 * 1024;
const photoTypes = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];

class TurnPhoto {
  const TurnPhoto(this.mime, this.bytes);

  final String mime;
  final Uint8List bytes;

  void validate() {
    if (!photoTypes.contains(mime) ||
        bytes.isEmpty ||
        bytes.length > maxPhotoBytes) {
      throw const FormatException('照片须为 5 MiB 以内的 JPEG、PNG、GIF 或 WebP');
    }
  }
}
