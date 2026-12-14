import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/scheduler.dart' show Ticker;

import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart' show formatDuration;
import 'player.dart';
import 'recorder.dart';

/// Полоски волны: сыгранная часть — цветом [active], остальное — [idle].
class VoiceWave extends StatelessWidget {
  const VoiceWave({
    super.key,
    required this.levels,
    required this.progress,
    required this.active,
    required this.idle,
    this.height = 28,
  });

  final List<double> levels;
  final double progress;
  final Color active;
  final Color idle;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: CustomPaint(painter: _WavePainter(levels, progress, active, idle), size: Size.infinite),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.progress, this.active, this.idle);

  final List<double> levels;
  final double progress;
  final Color active;
  final Color idle;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0, gap = 2.0;
    final count = math.max(1, ((size.width + gap) / (bar + gap)).floor());
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    for (var i = 0; i < count; i++) {
      // Волну растягиваем на ширину: уровней может быть меньше, чем полосок, и наоборот.
      final v = levels.isEmpty ? 0.15 : levels[math.min(levels.length - 1, i * levels.length ~/ count)];
      final h = math.max(3.0, v * size.height);
      final x = i * (bar + gap) + bar / 2;
      p.color = (i + 0.5) / count <= progress ? active : idle;
      canvas.drawLine(Offset(x, (size.height - h) / 2 + 1.5), Offset(x, (size.height + h) / 2 - 1.5), p);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) => o.progress != progress || o.levels != levels || o.active != active;
}

/// Голосовое в ленте: кнопка, волна (нажать или провести — перемотка), время, скорость.
class VoiceMessageView extends StatelessWidget {
  const VoiceMessageView({
    super.key,
    required this.track,
    required this.levels,
    required this.color,
    required this.background,
    this.mine = false,
    this.listened = false,
    this.showOutgoingDot = false,
    this.enabled = true,
  });

  /// Цвет пузыря — им рисуется значок на круглой кнопке.
  final Color background;

  /// Своё голосовое: точка означает «собеседник ещё не прослушал».
  final bool mine;
  final bool listened;
  final bool showOutgoingDot;

  final VoiceTrack track;
  final List<double> levels;

  /// Цвет текста пузыря: из него — полоски и кнопка.
  final Color color;

  /// Ещё не загружено на сервер — играть нечего.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final player = VoicePlayer.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final current = player.isCurrent(track.accountId, track.messageKey);
        final playing = current && player.playing;
        final loading = current && player.loading;
        final progress = current ? player.progress : 0.0;
        final time = current && (player.playing || player.position > Duration.zero)
            ? formatDuration(player.position.inMilliseconds)
            : formatDuration(track.durationMs);
        final unlistened = mine
            ? (showOutgoingDot && !listened)
            : (!listened && !current && !player.heard.contains(track.messageKey));
        return SizedBox(
          width: 240,
          child: Row(
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Material(
                  color: color,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: enabled ? () => player.toggle(track) : null,
                    child: loading
                        ? Padding(
                            padding: const EdgeInsets.all(12),
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: background),
                          )
                        : Icon(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: background,
                            size: 28,
                            semanticLabel: playing ? 'Пауза' : 'Слушать',
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LayoutBuilder(
                      builder: (context, box) {
                        void seekAt(double dx) {
                          if (enabled) player.seekTrack(track, dx / box.maxWidth);
                        }

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => seekAt(d.localPosition.dx),
                          onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
                          child: VoiceWave(
                            levels: levels,
                            progress: progress,
                            active: color,
                            idle: color.withValues(alpha: 0.35),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(time, style: TextStyle(color: color.withValues(alpha: 0.8), fontSize: 12)),
                        if (unlistened) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                          ),
                        ],
                        const Spacer(),
                        if (current)
                          GestureDetector(
                            onLongPressStart: (details) async {
                              final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
                              if (overlay == null) return;
                              final pos = details.globalPosition;
                              final chosen = await showMenu<double>(
                                context: context,
                                position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
                                items: const [
                                  PopupMenuItem(value: 0.5, child: Text('0,5×')),
                                  PopupMenuItem(value: 1.0, child: Text('1×')),
                                  PopupMenuItem(value: 1.5, child: Text('1,5×')),
                                  PopupMenuItem(value: 2.0, child: Text('2×')),
                                ],
                              );
                              if (chosen != null) await player.setSpeed(chosen);
                            },
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: player.cycleSpeed,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                child: Text(
                                  _speed(player.speed),
                                  style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _speed(double v) => v == 0.5 ? '0,5×' : (v == 1 ? '1×' : (v == 1.5 ? '1,5×' : '2×'));

/// Плашка «сейчас играет» сверху приложения: кто, пауза, скорость, закрыть.
class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({super.key, this.onOpen});

  /// Нажали на плашку — открыть чат с этим голосовым.
  final void Function(VoiceTrack t)? onOpen;

  @override
  Widget build(BuildContext context) {
    final player = VoicePlayer.instance;
    final s = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final t = player.current;
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: t == null
              ? const SizedBox(width: double.infinity)
              : Material(
                  color: s.surfaceContainerHigh,
                  child: SafeArea(
                    bottom: false,
                    child: InkWell(
                      onTap: onOpen == null ? null : () => onOpen!(t),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            height: 48,
                            child: Row(
                              children: [
                                // Плашка стоит над навигатором, где нет Overlay, — подсказки
                                // (tooltip) там падают; подпись для читалки экрана — через Semantics.
                                IconButton(
                                  onPressed: player.playing ? player.pause : player.resume,
                                  icon: Icon(
                                    player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                    color: s.primary,
                                    semanticLabel: player.playing ? 'Пауза' : 'Продолжить',
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        t.title.isEmpty ? 'Голосовое сообщение' : t.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                      ),
                                      Text(
                                        player.error ??
                                            '${formatDuration(player.position.inMilliseconds)} / '
                                                '${formatDuration(player.duration.inMilliseconds > 0 ? player.duration.inMilliseconds : t.durationMs)}'
                                                '${t.subtitle.isEmpty || t.subtitle == t.title ? '' : ' · ${t.subtitle}'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: player.error != null ? s.error : s.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: player.cycleSpeed,
                                  style: TextButton.styleFrom(minimumSize: const Size(44, 36)),
                                  child: Text(_speed(player.speed)),
                                ),
                                IconButton(
                                  onPressed: player.stop,
                                  icon: const Icon(Icons.close_rounded, semanticLabel: 'Закрыть'),
                                ),
                              ],
                            ),
                          ),
                          LinearProgressIndicator(
                            value: player.progress,
                            minHeight: 2,
                            backgroundColor: Colors.transparent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// Живая громкость для записи: каждый кадр плавно подтягивается к последнему
/// измерению и раз в [slot] откладывает полоску в историю. Волна едет по кадрам,
/// а не по приходу измерений — поэтому ровно, даже если микрофон отдаёт их рывками.
class VoiceMeter extends ChangeNotifier {
  VoiceMeter(this.recorder);

  final VoiceRecorder recorder;
  static const slot = Duration(milliseconds: 90);
  static const keep = 160;

  /// Сглаженная громкость 0..1.
  double level = 0;

  /// Отложенные полоски, новые — в конце.
  final bars = <double>[];

  /// Доля текущего слота 0..1 — на столько волна уже сдвинулась влево.
  double phase = 0;

  /// Самое громкое в текущем слоте — это будущая полоска.
  double peak = 0;

  Duration elapsed = Duration.zero;
  Duration _last = Duration.zero;
  int _slots = 0;

  void reset() {
    level = 0;
    peak = 0;
    phase = 0;
    bars.clear();
    _slots = 0;
    _last = Duration.zero;
    elapsed = Duration.zero;
  }

  void tick(Duration t) {
    final dt = _last == Duration.zero ? 1 / 60 : (t - _last).inMicroseconds / 1e6;
    _last = t;
    final target = recorder.level;
    // Вверх — быстро, вниз — мягче: как стрелка индикатора.
    final k = 1 - math.exp(-dt / (target > level ? 0.045 : 0.14));
    level += (target - level) * k;
    elapsed = recorder.elapsed;
    final ms = elapsed.inMilliseconds;
    final n = ms ~/ slot.inMilliseconds;
    if (n > _slots + 40) _slots = n; // долго не было кадров — не догоняем рывком
    while (_slots < n) {
      bars.add(peak);
      peak = level;
      _slots++;
    }
    if (bars.length > keep) bars.removeRange(0, bars.length - keep);
    peak = math.max(peak, level);
    phase = (ms % slot.inMilliseconds) / slot.inMilliseconds;
    notifyListeners();
  }
}

class _LiveWavePainter extends CustomPainter {
  _LiveWavePainter(this.meter, this.color) : super(repaint: meter);

  final VoiceMeter meter;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0, step = 5.5;
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar
      ..color = color;
    final mid = size.height / 2;
    void draw(double x, double v, double alpha) {
      if (x < -bar || x > size.width) return;
      final h = math.max(3.0, math.min(size.height, 3 + v * (size.height - 3)));
      p.color = color.withValues(alpha: alpha);
      canvas.drawLine(Offset(x, mid - h / 2 + 1.5), Offset(x, mid + h / 2 - 1.5), p);
    }

    // Новая полоска появляется у правого края и вместе с историей плавно едет влево:
    // за слот — ровно на один шаг, так что смена слота не видна.
    final right = size.width - bar / 2;
    final ph = meter.phase;
    draw(right - ph * step, meter.peak, 1);
    final b = meter.bars;
    for (var i = b.length - 1, k = 1; i >= 0; i--, k++) {
      final x = right - (k + ph) * step;
      if (x < -bar) break;
      draw(x, b[i], ((x + 8) / 40).clamp(0.0, 1.0)); // у левого края — в прозрачность
    }
  }

  @override
  bool shouldRepaint(_LiveWavePainter o) => o.meter != meter || o.color != color;
}

/// Строка записи вместо поля ввода. Пока палец держит микрофон — таймер, волна и
/// «влево — отмена»; после фиксации (потянули вверх) — корзина слева.
class RecordingRow extends StatefulWidget {
  const RecordingRow({
    super.key,
    required this.recorder,
    required this.locked,
    required this.drag,
    required this.onCancel,
    this.cancelAt = 120,
  });

  final VoiceRecorder recorder;
  final bool locked;

  /// Насколько палец ушёл от кнопки (x ≤ 0 — влево).
  final ValueListenable<Offset> drag;
  final VoidCallback onCancel;
  final double cancelAt;

  @override
  State<RecordingRow> createState() => _RecordingRowState();
}

class _RecordingRowState extends State<RecordingRow> with SingleTickerProviderStateMixin {
  late final _meter = VoiceMeter(widget.recorder);
  late final Ticker _ticker;
  final _time = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_meter.tick)..start();
    _meter.addListener(() => _time.value = _meter.elapsed.inSeconds);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _meter.dispose();
    _time.dispose();
    super.dispose();
  }

  static bool get _touch => Platform.isAndroid || Platform.isIOS;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final timer = ValueListenableBuilder<int>(
      valueListenable: _time,
      builder: (context, sec, _) {
        final left = widget.recorder.maxSeconds - sec;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatDuration(sec * 1000),
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
            ),
            if (left <= 30) ...[
              const SizedBox(width: 6),
              Text('ещё $left с', style: TextStyle(color: s.error, fontSize: 12)),
            ],
          ],
        );
      },
    );
    final wave = SizedBox(
      height: 32,
      child: RepaintBoundary(
        child: CustomPaint(painter: _LiveWavePainter(_meter, s.primary), size: Size.infinite),
      ),
    );
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          if (widget.locked)
            IconButton(
              tooltip: 'Удалить запись',
              iconSize: 26,
              onPressed: widget.onCancel,
              icon: Icon(Icons.delete_outline_rounded, color: s.error),
            )
          else
            const SizedBox(width: 14),
          const _RecDot(),
          const SizedBox(width: 8),
          timer,
          const SizedBox(width: 12),
          Expanded(child: wave),
          if (!widget.locked)
            ValueListenableBuilder<Offset>(
              valueListenable: widget.drag,
              builder: (context, d, _) {
                final pull = (-d.dx / widget.cancelAt).clamp(0.0, 1.0);
                return Transform.translate(
                  offset: Offset(d.dx * 0.6, 0),
                  child: Opacity(
                    opacity: 1 - pull * 0.8,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 10, right: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chevron_left_rounded, size: 20, color: s.onSurfaceVariant),
                          Text(
                            _touch ? 'Отмена' : 'Влево — отмена',
                            style: TextStyle(color: s.onSurfaceVariant, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Кнопка микрофона «как в Telegram»: зажал — пишет, отпустил — отправил,
/// увёл влево — отмена, вверх — запись фиксируется и пальцы свободны.
/// Сами решения принимает владелец по событиям [onDown]/[onMove]/[onUp];
/// здесь — кнопка и, пока держат, большой круг и замок над ней (в Overlay,
/// чтобы не обрезались краем панели).
class HoldMic extends StatefulWidget {
  const HoldMic({
    super.key,
    required this.recorder,
    required this.holding,
    required this.locked,
    required this.drag,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancelPointer,
    this.lockAt = 90,
    this.icon = Icons.mic_rounded,
    this.idleSemanticLabel = 'Записать голосовое: удерживайте',
    this.lockedSemanticLabel = 'Отправить голосовое',
    this.showOverlay = true,
    this.tooltip,
  });

  final VoiceRecorder recorder;
  final bool holding;
  final bool locked;
  final ValueListenable<Offset> drag;
  final VoidCallback onDown;
  final ValueChanged<Offset> onMove;
  final VoidCallback onUp;
  final VoidCallback onCancelPointer;
  final double lockAt;
  final IconData icon;
  final String idleSemanticLabel;
  final String lockedSemanticLabel;
  final bool showOverlay;
  final String? tooltip;

  @override
  State<HoldMic> createState() => _HoldMicState();
}

class _HoldMicState extends State<HoldMic> with SingleTickerProviderStateMixin {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  late final Ticker _ticker = createTicker(_tick);
  final _level = ValueNotifier<double>(0);
  Offset? _start;
  int? _pointer;
  Duration _last = Duration.zero;

  void _tick(Duration t) {
    final dt = _last == Duration.zero ? 1 / 60 : (t - _last).inMicroseconds / 1e6;
    _last = t;
    final target = widget.recorder.recording ? widget.recorder.level : 0.0;
    _level.value += (target - _level.value) * (1 - math.exp(-dt / 0.08));
  }

  @override
  void didUpdateWidget(HoldMic old) {
    super.didUpdateWidget(old);
    // Показывать/прятать Overlay во время сборки кадра нельзя — после кадра.
    if (old.holding != widget.holding || old.locked != widget.locked || old.showOverlay != widget.showOverlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  void _sync() {
    if (!mounted) return;
    final show = widget.showOverlay && widget.holding && !widget.locked;
    if (show && !_portal.isShowing) {
      _portal.show();
      _last = Duration.zero;
      if (!_ticker.isActive) _ticker.start();
    } else if (!show && _portal.isShowing) {
      _portal.hide();
      _ticker.stop();
      _level.value = 0;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final hideCircle = widget.holding && widget.showOverlay && !widget.locked;
    final button = Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: widget.locked ? s.primary : (hideCircle ? Colors.transparent : s.secondaryContainer),
      ),
      child: Icon(
        widget.locked ? Icons.arrow_upward_rounded : widget.icon,
        size: widget.locked ? 24 : 26,
        color: widget.locked ? s.onPrimary : (hideCircle ? Colors.transparent : s.onSecondaryContainer),
        semanticLabel: widget.locked ? widget.lockedSemanticLabel : widget.idleSemanticLabel,
      ),
    );
    final trigger = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (_pointer != null) return;
        if (e.kind == PointerDeviceKind.mouse && (e.buttons & kPrimaryMouseButton) == 0) return;
        _pointer = e.pointer;
        _start = e.position;
        widget.onDown();
      },
      onPointerMove: (e) {
        if (e.pointer != _pointer) return;
        final st = _start;
        if (st != null) widget.onMove(e.position - st);
      },
      onPointerUp: (e) {
        if (e.pointer != _pointer) return;
        _pointer = null;
        _start = null;
        widget.onUp();
      },
      onPointerCancel: (e) {
        if (e.pointer != _pointer) return;
        _pointer = null;
        _start = null;
        widget.onCancelPointer();
      },
      child: MouseRegion(cursor: SystemMouseCursors.click, child: button),
    );
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) => _overlay(context, s),
        child: widget.tooltip == null
            ? trigger
            : Tooltip(message: widget.tooltip!, triggerMode: TooltipTriggerMode.manual, child: trigger),
      ),
    );
  }

  // Align: в Overlay ребёнок иначе растягивается на весь экран, и смещение уезжает.
  Widget _overlay(BuildContext context, ColorScheme s) => Align(
    alignment: Alignment.topLeft,
    child: CompositedTransformFollower(
      link: _link,
      // Коробка 120×260: внизу круг (центр — на кнопке), над ним замок.
      targetAnchor: Alignment.center,
      followerAnchor: const Alignment(0, (200 / 260) * 2 - 1),
      child: IgnorePointer(
        child: SizedBox(
          width: 120,
          height: 260,
          child: ValueListenableBuilder<Offset>(
            valueListenable: widget.drag,
            builder: (context, d, _) {
              final up = (-d.dy / widget.lockAt).clamp(0.0, 1.0);
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.bottomCenter,
                children: [
                  // Замок над кнопкой: тянешь вверх — подъезжает и закрывается.
                  Positioned(
                    top: 6 + (1 - up) * 22,
                    child: Opacity(
                      opacity: 0.75 + up * 0.25,
                      child: Container(
                        width: 40,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: s.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: const [BoxShadow(blurRadius: 8, color: Color(0x33000000))],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(up >= 1 ? Icons.lock_rounded : Icons.lock_open_rounded, size: 20, color: s.primary),
                            const SizedBox(height: 4),
                            Icon(Icons.keyboard_arrow_up_rounded, size: 18, color: s.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Большой круг под пальцем «дышит» громкостью.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 140,
                    height: 120,
                    child: Transform.translate(
                      offset: Offset(d.dx.clamp(-140.0, 0.0) * 0.35, d.dy.clamp(-widget.lockAt, 0.0) * 0.5),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _level,
                        builder: (context, v, _) => Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 84 + v * 36,
                              height: 84 + v * 36,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: s.primary.withValues(alpha: 0.22),
                              ),
                            ),
                            Container(
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: s.primary),
                              child: Icon(widget.icon, size: 34, color: s.onPrimary),
                            ),
                          ],
                        ),
                      ),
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

class _RecDot extends StatefulWidget {
  const _RecDot();

  @override
  State<_RecDot> createState() => _RecDotState();
}

class _RecDotState extends State<_RecDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.25, end: 1.0).animate(_c),
    child: Container(
      width: 10,
      height: 10,
      decoration: const BoxDecoration(color: Color(0xFFE5484D), shape: BoxShape.circle),
    ),
  );
}
