import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Нажатие колеса задаёт точку отсчёта. Дальше от центра — быстрее.
class MiddleScroll extends StatefulWidget {
  const MiddleScroll({super.key, required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;
  @override
  State<MiddleScroll> createState() => _MiddleScrollState();
}

class _MiddleScrollState extends State<MiddleScroll> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_tick);
  Offset? _origin;
  double _dy = 0;
  Duration _previous = Duration.zero;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stop();
  }

  bool _key(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _stop();
      return true;
    }
    return false;
  }

  void _down(PointerDownEvent event) {
    if (_origin != null) {
      _stop();
      return;
    }
    if (event.kind != PointerDeviceKind.mouse || event.buttons != kMiddleMouseButton) return;
    setState(() => _origin = event.localPosition);
    _previous = Duration.zero;
    _dy = 0;
    HardwareKeyboard.instance.addHandler(_key);
    _ticker.start();
  }

  void _move(PointerEvent e) {
    if (_origin != null) _dy = e.localPosition.dy - _origin!.dy;
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _previous).inMicroseconds.clamp(0, 50000) / 1000000;
    _previous = elapsed;
    if (!widget.controller.hasClients || _dy.abs() < 10) return;
    final p = widget.controller.position;
    final speed = (_dy.abs() - 10).clamp(0, 400) * 6 * _dy.sign;
    final next = (p.pixels + speed * dt * (p.axisDirection == AxisDirection.up ? -1 : 1)).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if (next != p.pixels) p.jumpTo(next.toDouble());
  }

  void _stop() {
    if (_origin == null) return;
    _ticker.stop();
    HardwareKeyboard.instance.removeHandler(_key);
    setState(() => _origin = null);
  }

  @override
  void dispose() {
    if (_origin != null) HardwareKeyboard.instance.removeHandler(_key);
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = _origin;
    return MouseRegion(
      onExit: (_) => _stop(),
      cursor: o == null ? MouseCursor.defer : SystemMouseCursors.resizeUpDown,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerHover: _move,
        onPointerCancel: (_) => _stop(),
        onPointerSignal: (_) => _stop(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AbsorbPointer(absorbing: o != null, child: widget.child),
            if (o != null)
              Positioned(
                left: o.dx - 15,
                top: o.dy - 15,
                child: const IgnorePointer(
                  child: CircleAvatar(radius: 15, child: Icon(Icons.unfold_more_rounded, size: 22)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
