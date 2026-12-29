import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/paths.dart';
import '../core/platform.dart';

/// One set of colours. Night edition is Alcove's own; the accent is only for
/// what's new, selected or in progress.
class Tone {
  const Tone(this.id, this.name, this.dark, this.ground, this.panel, this.raised, this.raised2, this.line, this.line2, this.text, this.sec, this.faint, this.acc);
  final String id, name;
  final bool dark;
  final Color ground, panel, raised, raised2, line, line2, text, sec, faint, acc;
}

const tones = [
  Tone('night', 'Night edition', true, Color(0xFF101317), Color(0xFF151A1F), Color(0xFF1C2228), Color(0xFF272E36), Color(0xFF2A3138), Color(0xFF434C56), Color(0xFFEDE8DC), Color(0xFFB6B4AC), Color(0xFF8F9089), Color(0xFFFF7A5C)),
  Tone('black', 'Late edition', true, Color(0xFF000000), Color(0xFF0A0B0C), Color(0xFF141618), Color(0xFF1F2326), Color(0xFF212528), Color(0xFF3B4146), Color(0xFFE8E4DA), Color(0xFFAEACA5), Color(0xFF878883), Color(0xFFFF7A5C)),
  Tone('paper', 'Morning edition', false, Color(0xFFF6F2E9), Color(0xFFFCFAF4), Color(0xFFECE6D9), Color(0xFFE0D8C7), Color(0xFFDCD4C4), Color(0xFFB3A994), Color(0xFF1F1D19), Color(0xFF555046), Color(0xFF6F6759), Color(0xFFAE3519)),
];

const accents = <String, (Color, Color)>{
  'Press red': (Color(0xFFFF7A5C), Color(0xFFAE3519)),
  'Brass': (Color(0xFFE3B45B), Color(0xFF805600)),
  'Verdigris': (Color(0xFF6CC5AE), Color(0xFF12665A)),
  'Ink blue': (Color(0xFF82AEEB), Color(0xFF23528F)),
  'Plum': (Color(0xFFC79BE0), Color(0xFF713B90)),
};

/// One for each source, told apart on dark and on light. (The first is never the accent's red.)
const sourceColors = <(Color, Color)>[
  (Color(0xFF6FB1FF), Color(0xFF1F63B5)), (Color(0xFFFFC04D), Color(0xFFA86A00)), (Color(0xFF6ED39B), Color(0xFF1E7F4B)), (Color(0xFFD893FF), Color(0xFF8A3BB8)),
  (Color(0xFFFF7D7D), Color(0xFFBF2B2B)), (Color(0xFF4FD6DB), Color(0xFF0B7A80)), (Color(0xFFFF9FCB), Color(0xFFB9366F)), (Color(0xFFC5DB5B), Color(0xFF667500)),
  (Color(0xFFFF9A57), Color(0xFFB5500F)), (Color(0xFFA3A0FF), Color(0xFF4B47C4)), (Color(0xFFD9B391), Color(0xFF7D5533)), (Color(0xFFB9C6D3), Color(0xFF5A6875)),
];

const readingFonts = ['Source Serif', 'Literata', 'Newsreader', 'Atkinson', 'Inter'];

class Look extends ChangeNotifier {
  Look._();
  static final Look I = Look._();
  String toneId = 'night', accent = 'Press red', readFont = 'Source Serif';
  double uiSize = isPhone ? 14 : 13.5, readSize = isPhone ? 18 : 19, readLine = 1.6, readWidth = 940;
  Timer? _t;

  Tone get t => tones.firstWhere((x) => x.id == toneId, orElse: () => tones.first);
  Color get acc {
    final a = accents[accent] ?? accents.values.first;
    return t.dark ? a.$1 : a.$2;
  }

  Color get onAcc => t.dark ? const Color(0xFF14100C) : Colors.white;
  Color get ok => t.dark ? const Color(0xFF7FC79C) : const Color(0xFF25714A);
  Color get warn => t.dark ? const Color(0xFFE6B65F) : const Color(0xFF855800);
  Color get danger => t.dark ? const Color(0xFFF2666F) : const Color(0xFFB3202C);

  void load() {
    try {
      final m = jsonDecode(File(AppPaths.I.appearanceFile).readAsStringSync()) as Map;
      toneId = m['tone'] as String? ?? toneId;
      accent = m['accent'] as String? ?? accent;
      readFont = m['readFont'] as String? ?? readFont;
      uiSize = (m['uiSize'] as num?)?.toDouble() ?? uiSize;
      readSize = (m['readSize'] as num?)?.toDouble() ?? readSize;
      readLine = (m['readLine'] as num?)?.toDouble() ?? readLine;
      final w = (m['readWidth'] as num?)?.toDouble();
      // 1.1 made the column 30% wider; a width chosen before that grows with it, once.
      if (w != null) readWidth = m['wide'] == true ? w : (w * 1.3 / 20).round() * 20;
    } catch (_) {}
  }

  void change(void Function() f) {
    f();
    notifyListeners();
    // Colours and sizes are read everywhere, so everything on the screen is drawn again.
    void again(Element e) {
      e.markNeedsBuild();
      e.visitChildren(again);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(again);
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 300), () {
      try {
        writeStringSafelySync(AppPaths.I.appearanceFile, jsonEncode({'tone': toneId, 'accent': accent, 'readFont': readFont, 'uiSize': uiSize, 'readSize': readSize, 'readLine': readLine, 'readWidth': readWidth, 'wide': true}));
      } catch (_) {}
    });
  }

  void reset() => change(() {
    toneId = 'night';
    accent = 'Press red';
    readFont = 'Source Serif';
    uiSize = isPhone ? 14 : 13.5;
    readSize = isPhone ? 18 : 19;
    readLine = 1.6;
    readWidth = 940;
  });

  ThemeData theme() {
    final x = t, b = x.dark ? Brightness.dark : Brightness.light;
    return ThemeData(
      brightness: b,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: x.ground,
      canvasColor: x.panel,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      colorScheme: ColorScheme.fromSeed(seedColor: acc, brightness: b).copyWith(primary: acc, onPrimary: onAcc, surface: x.panel, onSurface: x.text, error: danger),
      textSelectionTheme: TextSelectionThemeData(cursorColor: acc, selectionColor: acc.withValues(alpha: 0.3), selectionHandleColor: acc),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(color: x.raised2, border: Border.all(color: x.line2), borderRadius: BorderRadius.circular(3)),
        textStyle: TextStyle(color: x.text, fontSize: 12, fontFamily: 'Inter'),
      ),
      scrollbarTheme: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(x.line2), thickness: const WidgetStatePropertyAll(8), radius: const Radius.circular(4)),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder()}),
    );
  }
}

Tone get tk => Look.I.t;
Look get lk => Look.I;

/// Plain type, for buttons, lists and settings.
TextStyle ts({double? size, FontWeight? w, Color? c, bool mono = false, bool tab = false, double h = 1.35}) => TextStyle(
  fontSize: size ?? lk.uiSize, fontWeight: w, color: c ?? tk.text, fontFamily: mono ? 'JetBrains Mono' : 'Inter', fontFeatures: tab ? const [FontFeature.tabularFigures()] : null, height: h,
);

/// Headline type.
TextStyle hs(double size, {Color? c, FontWeight w = FontWeight.w600, bool italic = false, double h = 1.14}) => TextStyle(
  fontSize: size, fontWeight: w, color: c ?? tk.text, fontFamily: 'Newsreader', fontStyle: italic ? FontStyle.italic : null, height: h, letterSpacing: size > 26 ? -0.4 : 0,
);
