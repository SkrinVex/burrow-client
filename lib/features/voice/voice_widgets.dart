import 'dart:math' as math;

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
    this.enabled = true,
  });

  /// Цвет пузыря — им рисуется значок на круглой кнопке.
  final Color background;

  /// Своё голосовое: точки «не прослушано» нет.
  final bool mine;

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
                        if (!mine && !current && !player.heard.contains(track.messageKey)) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                          ),
                        ],
                        const Spacer(),
                        if (current)
                          InkWell(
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

String _speed(double v) => v == 1 ? '1×' : (v == 1.5 ? '1,5×' : '2×');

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

/// Строка записи вместо поля ввода: удалить, таймер с красной точкой, живая волна, отправить.
class RecordingRow extends StatelessWidget {
  const RecordingRow({super.key, required this.recorder, required this.onCancel, required this.onSend});

  final VoiceRecorder recorder;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) {
        final left = recorder.maxSeconds - recorder.elapsed.inSeconds;
        final recent = recorder.levels.length > 48
            ? recorder.levels.sublist(recorder.levels.length - 48)
            : recorder.levels;
        return Row(
          children: [
            IconButton(
              tooltip: 'Удалить запись',
              iconSize: 26,
              onPressed: onCancel,
              icon: Icon(Icons.delete_outline_rounded, color: s.error),
            ),
            const _RecDot(),
            const SizedBox(width: 8),
            Text(
              formatDuration(recorder.elapsed.inMilliseconds),
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: VoiceWave(levels: recent, progress: 1, active: s.primary, idle: s.primary, height: 32),
            ),
            if (left <= 30) ...[
              const SizedBox(width: 8),
              Text('ещё $left с', style: TextStyle(color: s.error, fontSize: 12)),
            ],
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Отправить голосовое',
              iconSize: 24,
              style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
              onPressed: onSend,
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
          ],
        );
      },
    );
  }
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
