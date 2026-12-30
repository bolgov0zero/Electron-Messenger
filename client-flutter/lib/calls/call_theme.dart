import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:material_ui/material_ui.dart';

import '../ui/design/icons.dart';
import '../ui/design/tokens.dart';

// Цвета и значки окон звонка — call.css и callin.css: их окна подключают не весь клиент, а только эти значения.

class CallColors {
  const CallColors._({
    required this.dark,
    required this.modalBg,
    required this.surf2,
    required this.text,
    required this.text2,
    required this.muted,
    required this.accent,
    required this.accentFill,
    required this.accentInk,
    required this.card2,
    required this.hover,
    required this.danger,
    required this.dangerBg,
    required this.ok,
    required this.no,
    required this.scrim,
    required this.vpanel,
    required this.vbtn,
    required this.vbtn2,
    required this.popShadow,
    required this.cardShadow,
  });

  final bool dark;
  final Color modalBg, surf2, text, text2, muted, accent, accentFill, accentInk, card2, hover, danger, dangerBg, ok, no, scrim, vpanel, vbtn, vbtn2;
  final List<BoxShadow> popShadow, cardShadow;

  /// [accent] — '#rrggbb' из главного окна, пусто — бирюзовый.
  factory CallColors(bool dark, String accent) {
    final hex = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(accent)?.group(1);
    final color = hex == null ? const Color(0xFF1FA88C) : Color(0xFF000000 | int.parse(hex, radix: 16));
    final modalBg = dark ? const Color(0xFF18202A) : const Color(0xFFFDFCFA);
    final text = dark ? const Color(0xFFEEF2F6) : const Color(0xFF1D1B19);
    final danger = dark ? const Color(0xFFEF6F6F) : const Color(0xFFD23A3A);
    Color mix(Color a, Color b, double share) => Color.lerp(b, a, share)!;
    return CallColors._(
      dark: dark,
      modalBg: modalBg,
      surf2: dark ? const Color(0xFF222D3A) : const Color(0xFFF3F0EB),
      text: text,
      text2: dark ? text.withValues(alpha: .74) : const Color(0xFF5B554E),
      muted: dark ? text.withValues(alpha: .56) : const Color(0xFF766E65),
      accent: color,
      accentFill: mix(color, Colors.black, dark ? .57 : .72),
      accentInk: dark ? mix(color, Colors.white, .70) : mix(color, Colors.black, .72),
      card2: mix(text, modalBg, dark ? .10 : .08),
      hover: text.withValues(alpha: dark ? .07 : .05),
      danger: danger,
      dangerBg: mix(danger, modalBg, dark ? .14 : .11),
      ok: dark ? const Color(0xFF3AAE68) : const Color(0xFF2F9E5B),
      no: dark ? const Color(0xFFE05A5A) : const Color(0xFFD94A4A),
      scrim: dark ? const Color(0x80000000) : const Color(0x52281C10),
      vpanel: dark ? const Color(0xFF0D141B) : const Color(0xFF25221F),
      vbtn: dark ? const Color(0xFF283444) : const Color(0xFF38342F),
      vbtn2: dark ? const Color(0xFF344457) : const Color(0xFF45403A),
      popShadow: dark
          ? [cssShadow(0, 2, 6, const Color(0x66000000)), cssShadow(0, 18, 44, const Color(0x8C000000))]
          : [cssShadow(0, 2, 6, const Color(0x143C2814)), cssShadow(0, 18, 44, const Color(0x293C2814))],
      cardShadow: dark
          ? [cssShadow(0, 1, 3, const Color(0x73000000)), cssShadow(0, 6, 14, const Color(0x99000000), spread: -2)]
          : [cssShadow(0, 1, 3, const Color(0x1F3C2814)), cssShadow(0, 6, 14, const Color(0x383C2814), spread: -2)],
    );
  }
}

const micOffIcon = AppIcon(
    '<line x1="2" x2="22" y1="2" y2="22"/><path d="M18.89 13.23A7.12 7.12 0 0 0 19 12v-2"/><path d="M5 10v2a7 7 0 0 0 12 5"/><path d="M15 9.34V5a3 3 0 0 0-5.68-1.33"/><path d="M9 9v3a3 3 0 0 0 5.12 2.12"/><line x1="12" x2="12" y1="19" y2="22"/>');
const camOffIcon = AppIcon(
    '<path d="M10.66 6H14a2 2 0 0 1 2 2v2.5l5.248-3.062A.5.5 0 0 1 22 7.87v8.196"/><path d="M16 16a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h2"/><path d="m2 2 20 20"/>');
const screenIcon = AppIcon('<path d="m9 10 3-3 3 3"/><path d="M12 13V7"/><rect width="20" height="14" x="2" y="3" rx="2"/><path d="M12 17v4"/><path d="M8 21h8"/>');
const speakerIcon = AppIcon('<path d="M11 5 6 9H2v6h4l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/><path d="M19 5a10 10 0 0 1 0 14"/>');
const flipCameraIcon = AppIcon(
    '<path d="M11 19H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h5"/><path d="M13 5h7a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-5"/><circle cx="12" cy="12" r="3"/><path d="m18 22-3-3 3-3"/><path d="m6 2 3 3-3 3"/>');
const addPersonIcon = AppIcon('<path d="M2 21a8 8 0 0 1 13.292-6"/><circle cx="10" cy="8" r="5"/><path d="M19 16v6"/><path d="M22 19h-6"/>');

int hueOf(int id) => (id * 47) % 360;

Color hsl(num h, double s, double l) => HSLColor.fromAHSL(1, (h % 360).toDouble(), s, l).toColor();

/// Отпечаток в том же виде, в каком его присылает сервер чата: AA:BB:…
String fingerprint(List<int> der) => sha256.convert(der).bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(':');

/// Как pinCert в main.js: сертификат сервера звонков принимается по отпечатку и только для его узла.
/// Ставится до первого соединения — dart:io не пересоздаёт клиента для WebSocket.
class PinnedCerts extends HttpOverrides {
  final pins = <String, String>{};

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..badCertificateCallback = (cert, host, port) => pins[host] == fingerprint(cert.der);

  void pin(String url, String fp) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'wss' || !RegExp(r'^([0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2}$').hasMatch(fp)) return;
    pins[uri.host] = fp.toUpperCase();
  }
}
