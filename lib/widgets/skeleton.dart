import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

/// Мягкий перелив по заготовкам, пока данные грузятся: блик идёт слева направо.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.onSurface;
    // Без анимаций в системе — просто спокойные заготовки.
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final x = _c.value * 3 - 1; // блик проходит от -1 до 2 ширины
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (r) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [base.withValues(alpha: 0.06), base.withValues(alpha: 0.16), base.withValues(alpha: 0.06)],
            stops: [(x - 0.35).clamp(0, 1), x.clamp(0, 1), (x + 0.35).clamp(0, 1)],
          ).createShader(r),
          child: child,
        );
      },
    );
  }
}

/// Заготовка переписки, пока открывается чат: пузыри разной длины слева и справа.
/// [channel] — посты канала: широкие карточки одна под другой.
class ChatSkeleton extends StatelessWidget {
  const ChatSkeleton({super.key, this.channel = false});

  final bool channel;

  // (справа ли, доля ширины, строк) — снизу вверх, как лента.
  static const _chat = [
    (true, 0.46, 1),
    (false, 0.62, 2),
    (false, 0.38, 1),
    (true, 0.70, 2),
    (false, 0.52, 1),
    (true, 0.34, 1),
    (false, 0.66, 3),
    (true, 0.50, 1),
  ];

  static const _posts = [(false, 0.86, 3), (false, 0.86, 2), (false, 0.86, 4), (false, 0.86, 2)];

  @override
  Widget build(BuildContext context) {
    // Цвета настоящих пузырей, только приглушённые: свои — оранжевым, чужие — как входящие.
    final b = context.burrow;
    final inFill = b.bubbleIn.withValues(alpha: 0.75);
    final outFill = b.bubbleOut.withValues(alpha: 0.22);
    return Semantics(
      label: 'Загрузка сообщений',
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) => Shimmer(
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.bottomCenter,
                maxHeight: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (right, share, lines) in (channel ? _posts : _chat).reversed)
                        Align(
                          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            width: (box.maxWidth - 20) * share,
                            height: 22.0 + lines * 19,
                            margin: const EdgeInsets.only(top: 8),
                            decoration: BoxDecoration(
                              color: right ? outFill : inFill,
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(Radii.bubble),
                                topRight: const Radius.circular(Radii.bubble),
                                bottomLeft: Radius.circular(right ? Radii.bubble : 6),
                                bottomRight: Radius.circular(right ? 6 : Radii.bubble),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Заготовка списка чатов: кружок аватарки и две строки.
class ChatListSkeleton extends StatelessWidget {
  const ChatListSkeleton({super.key});

  static const _widths = [0.55, 0.40, 0.62, 0.35, 0.48, 0.58, 0.42];

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08);
    Widget bar(double w, double h) => FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: w,
      child: Container(
        height: h,
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(h / 2)),
      ),
    );
    return Semantics(
      label: 'Загрузка чатов',
      child: ExcludeSemantics(
        child: Shimmer(
          child: ListView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 96),
            children: [
              for (final w in _widths)
                Container(
                  height: 76,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(Radii.tile),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [bar(w, 14), const SizedBox(height: 10), bar(w + 0.25, 11)],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
