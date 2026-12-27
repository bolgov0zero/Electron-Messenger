// Вложение сообщения: фото, видео, файл, голосовое или GIF (attachBlockHtml в app.js).
class Att {
  Att(this.json);

  final Map<String, dynamic> json;

  static Att? of(Object? value) => value is Map<String, dynamic> ? Att(value) : null;

  String get url => json['url'] as String? ?? '';
  String get thumb => json['thumb'] as String? ?? '';
  String get mime => json['mime'] as String? ?? '';
  String get name => json['name'] as String? ?? '';
  int get size => (json['size'] as num?)?.toInt() ?? 0;
  double get width => (json['width'] as num?)?.toDouble() ?? 0;
  double get height => (json['height'] as num?)?.toDouble() ?? 0;
  bool get expired => json['expired'] == true || json['expired'] == 1;
  Object? get unavailable => json['unavailable'];
  bool get encrypted => json['enc'] == 1 || json['enc'] == true;
  /// Чат, ключом которого зашифрован файл, и вектор шифрования.
  int get secretChat => (json['chat'] as num?)?.toInt() ?? 0;
  String get fiv => json['fiv'] as String? ?? '';
  Map<String, dynamic>? get gif => json['gif'] as Map<String, dynamic>?;
  Map<String, dynamic>? get voice => json['voice'] as Map<String, dynamic>?;
  bool get isImage => mime.startsWith('image/');
  bool get isVideo => mime.startsWith('video/');

  /// Фото или видео, которое можно показать плиткой.
  /// В секретном чате так показываются только картинки, остальное — файлом.
  bool get isMedia => url.isNotEmpty && !expired && unavailable == null && gif == null && (isImage || (isVideo && !encrypted));
  bool get isVoice => url.isNotEmpty && !expired && !encrypted && voice != null;

  /// Все вложения сообщения по порядку.
  List<Att> get all => [
        this,
        if (json['more'] is List)
          for (final a in (json['more'] as List).whereType<Map<String, dynamic>>()) Att(a),
      ];

  /// Фото в ленте — превью 720 px, а не миниатюра и не оригинал.
  String get previewPath {
    if (encrypted) return url;
    final match = RegExp(r'^/files/([\w.\-]+\.(?:jpe?g|png|webp))$', caseSensitive: false).firstMatch(url);
    final name = match?.group(1);
    if (name != null && !name.startsWith('enc_') && !mime.contains('gif')) return '/fp/$name';
    return thumb.isNotEmpty ? thumb : url;
  }

  String get sizeLabel => size <= 0 ? '' : (size > 1048576 ? '${(size / 1048576).toStringAsFixed(1)} МБ' : '${(size / 1024).round()} КБ');
}
