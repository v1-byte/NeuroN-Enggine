import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_info.dart';
import 'theme.dart';

/// Teks merek yang tampil di animasi pembuka.
const kSplashBrand = 'Frostbyte Tech';

/// Menampilkan animasi pembuka sekali saat aplikasi dibuka, lalu memudar ke [child].
/// [child] baru dibangun setelah animasi selesai, jadi proses boot dan onboarding
/// berjalan sesudahnya, bukan di belakang animasi. Ketuk layar untuk melewati.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  late bool _showSplash = widget.enabled;

  void _finish() {
    if (mounted && _showSplash) setState(() => _showSplash = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 450),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _showSplash
            ? FrostbyteSplash(key: const ValueKey('splash'), onFinished: _finish)
            : KeyedSubtree(key: const ValueKey('app'), child: widget.child),
      );
}

class FrostbyteSplash extends StatefulWidget {
  const FrostbyteSplash({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<FrostbyteSplash> createState() => _FrostbyteSplashState();
}

class _FrostbyteSplashState extends State<FrostbyteSplash> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  Timer? _holdTimer;
  bool _finished = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) {
        // Tahan sebentar supaya tulisan sempat terbaca.
        _holdTimer = Timer(const Duration(milliseconds: 350), _finish);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Hormati pengaturan "hapus animasi" di Android: tampil singkat tanpa gerak.
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
      _holdTimer = Timer(const Duration(milliseconds: 600), _finish);
    } else {
      _c.forward();
    }
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinished();
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  double _span(double t, double from, double to, [Curve curve = Curves.linear]) {
    if (t <= from) return 0;
    if (t >= to) return 1;
    return curve.transform((t - from) / (to - from));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _finish,
      child: Scaffold(
        backgroundColor: ink,
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.15),
              radius: 0.95,
              colors: [Color(0xFF1C2347), ink],
            ),
          ),
          child: SafeArea(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final t = _c.value;
                final logoIn = _span(t, 0.0, 0.38, Curves.easeOutBack);
                final logoFade = _span(t, 0.0, 0.2, Curves.easeOut);
                final tagIn = _span(t, 0.72, 0.95, Curves.easeOut);
                final lineIn = _span(t, 0.1, 0.95, Curves.easeInOut);
                final shimmer = _span(t, 0.62, 1.0, Curves.easeInOut);
                return Column(
                  children: [
                    const Spacer(flex: 5),
                    _logo(t, logoIn, logoFade),
                    const SizedBox(height: 26),
                    _brandText(t, shimmer),
                    const SizedBox(height: 14),
                    _progressLine(lineIn),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: tagIn,
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - tagIn)),
                        child: const Text(kMakerTagline, style: TextStyle(color: muted, fontSize: 12, letterSpacing: 1.2)),
                      ),
                    ),
                    const Spacer(flex: 6),
                    Opacity(
                      opacity: tagIn,
                      child: const Padding(
                        padding: EdgeInsets.only(bottom: 22),
                        child: Text('$kAppName · v$kAppVersion', style: TextStyle(color: muted, fontSize: 10.5)),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _logo(double t, double scaleT, double fade) {
    final pulse = 0.5 + 0.5 * math.sin(t * math.pi * 4);
    return Opacity(
      opacity: fade,
      child: Transform.scale(
        scale: 0.55 + 0.45 * scaleT,
        child: Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [blue, purple]),
            boxShadow: [BoxShadow(color: blue.withOpacity(0.25 + 0.30 * pulse), blurRadius: 30 + 14 * pulse, spreadRadius: 1)],
          ),
          child: Transform.rotate(
            angle: t * math.pi / 3,
            child: const Icon(Icons.ac_unit_rounded, size: 54, color: Colors.white),
          ),
        ),
      ),
    );
  }

  /// Huruf muncul satu per satu, lalu kilau cahaya menyapu dari kiri ke kanan.
  Widget _brandText(double t, double shimmer) {
    const chars = kSplashBrand;
    final n = chars.length;
    final letters = <Widget>[];
    for (var i = 0; i < n; i++) {
      final start = 0.26 + 0.34 * (i / n);
      final p = _span(t, start, start + 0.14, Curves.easeOut);
      letters.add(Opacity(
        opacity: p,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - p)),
          child: Text(
            chars[i],
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: Colors.white),
          ),
        ),
      ));
    }
    return Semantics(
      label: kSplashBrand,
      child: ExcludeSemantics(
        child: ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            colors: const [Color(0xFFDCE8FF), Colors.white, Color(0xFFDCE8FF)],
            stops: const [0.35, 0.5, 0.65],
            transform: _SlideGradient(-1.3 + 2.6 * shimmer),
          ).createShader(bounds),
          child: Row(mainAxisSize: MainAxisSize.min, children: letters),
        ),
      ),
    );
  }

  Widget _progressLine(double p) => SizedBox(
        width: 150,
        height: 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(children: [
            Container(color: line),
            FractionallySizedBox(
              widthFactor: p,
              child: Container(decoration: const BoxDecoration(gradient: LinearGradient(colors: [blue, purple]))),
            ),
          ]),
        ),
      );
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.percent);
  final double percent;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * percent, 0, 0);
}
