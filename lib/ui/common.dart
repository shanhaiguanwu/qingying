import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/catalog.dart';
import '../data/catalog_diagnostics.dart';
import '../domain/models.dart';
import '../data/watch_frames.dart';
import 'theme.dart';

void message(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );
}

/// Wait for the outgoing route to remove its TextFields before callers dispose controllers.
Future<T?> showSettledDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  final route = DialogRoute<T>(context: context, builder: builder);
  final value = await Navigator.of(context).push<T>(route);
  await route.completed;
  return value;
}

String readableError(Object error) {
  if (error is FormatException) {
    return error.message.trim().isEmpty ? '数据格式异常，请稍后重试' : error.message;
  }
  final classified = classifyNetworkError(error);
  if (classified.kind != NetworkErrorKind.other) {
    return '${classified.shortText}：${classified.hint}';
  }
  final s = error.toString();
  return s
      .replaceFirst('FormatException: ', '')
      .replaceFirst('Exception: ', '');
}

String clock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.inHours > 0 ? '${two(d.inHours)}:' : ''}${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// 首页、搜索和片库共用的影片网格，列数随可用宽度变化。
SliverGridDelegate filmGrid(double width) {
  final count = (width / 118).round().clamp(2, 6);
  final tile = (width - 14 * (count - 1)) / count;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: count,
    crossAxisSpacing: 14,
    mainAxisSpacing: 18,
    childAspectRatio: tile / (tile * 1.5 + 50),
  );
}

class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      gradient: brandGradient,
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: size * .7),
  );
}

class EmptyView extends StatelessWidget {
  final String title, description;
  final IconData icon;
  final Widget? action;
  const EmptyView({
    super.key,
    required this.title,
    this.description = '',
    this.icon = Icons.movie_filter_outlined,
    this.action,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 40, color: scheme.primary),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.6),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 24), action!],
          ],
        ),
      ),
    );
  }
}

const _posterHeaders = {
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
};

class Poster extends StatefulWidget {
  final Film film;
  final double? width;
  const Poster(this.film, {super.key, this.width});

  @override
  State<Poster> createState() => _PosterState();
}

class _PosterState extends State<Poster> {
  static const _retryDelays = [
    Duration(milliseconds: 800),
    Duration(milliseconds: 2500),
  ];

  int _attempt = 0;
  int _handledFailureAttempt = -1;
  bool _reportedLoaded = false;
  Timer? _retryTimer;

  String get _posterUrl => normalizePosterUrl(widget.film.poster);

  @override
  void didUpdateWidget(covariant Poster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (normalizePosterUrl(oldWidget.film.poster) != _posterUrl) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _attempt = 0;
      _handledFailureAttempt = -1;
      _reportedLoaded = false;
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _onImageError(String url, Object error) {
    if (_handledFailureAttempt == _attempt) return;
    _handledFailureAttempt = _attempt;
    unawaited(NetworkImage(url, headers: _posterHeaders).evict());
    if (_attempt < _retryDelays.length) {
      PosterDiagnostics.instance.recordRetry();
      final delay = _retryDelays[_attempt];
      _retryTimer?.cancel();
      _retryTimer = Timer(delay, () {
        if (!mounted) return;
        setState(() => _attempt++);
      });
      return;
    }
    PosterDiagnostics.instance.recordFailure(error);
  }

  @override
  Widget build(BuildContext context) {
    final film = widget.film;
    final width = widget.width;
    final posterUrl = _posterUrl;
    // 列表里的缩略图只保留底色或封面，不叠标题、备注和评分。
    final small = width != null && width < 80;
    // 窄卡片放不下更新标签，留着只会截断成半句。
    final narrow = width != null && width < 110;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: posterTones(film.title, theme.brightness),
                ),
              ),
              child: small
                  ? const SizedBox.shrink()
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 30),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.movie_outlined,
                              size: 26,
                              color: muted.withValues(alpha: .5),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              film.title,
                              textAlign: TextAlign.center,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: muted.withValues(alpha: .9),
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            if (posterUrl.isNotEmpty)
              Image.network(
                posterUrl,
                key: ValueKey('$posterUrl#$_attempt'),
                headers: _posterHeaders,
                fit: BoxFit.cover,
                frameBuilder:
                    (context, child, frame, wasSynchronouslyLoaded) {
                      if (frame != null && !_reportedLoaded) {
                        _reportedLoaded = true;
                        PosterDiagnostics.instance.recordLoaded(
                          afterRetry: _attempt > 0,
                        );
                      }
                      return wasSynchronouslyLoaded
                          ? child
                          : AnimatedOpacity(
                              opacity: frame == null ? 0 : 1,
                              duration: const Duration(milliseconds: 240),
                              child: child,
                            );
                    },
                errorBuilder: (_, error, stack) {
                  _onImageError(posterUrl, error);
                  return const SizedBox.shrink();
                },
              ),
            if (!small) ...[
              if (!narrow && (film.remarks.isNotEmpty || film.genre.isNotEmpty))
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        film.remarks.isEmpty ? film.genre : film.remarks,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              if (film.score.isNotEmpty && film.score != '0.0')
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      film.score,
                      style: const TextStyle(
                        color: Color(0xFFFFD166),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class FilmTile extends StatelessWidget {
  final Film film;
  final VoidCallback onTap;
  const FilmTile(this.film, {super.key, required this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Poster(film)),
        const SizedBox(height: 8),
        Text(
          film.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
        const SizedBox(height: 2),
        Text(
          [film.year, film.area].where((x) => x.isNotEmpty).join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

/// 加载影片网格时的占位，切换分类不再整页转圈再突然出现内容。
class SkeletonTile extends StatefulWidget {
  const SkeletonTile({super.key});
  @override
  State<SkeletonTile> createState() => _SkeletonTileState();
}

class _SkeletonTileState extends State<SkeletonTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget block(double? width, double? height, double radius) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    return FadeTransition(
      opacity: Tween<double>(begin: .45, end: .9).animate(controller),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: block(null, null, 16)),
          const SizedBox(height: 10),
          block(96, 14, 7),
          const SizedBox(height: 8),
          block(64, 11, 6),
        ],
      ),
    );
  }
}

/// 继续观看的横向封面：优先显示退出播放时留下的最后一帧，其次是海报，
/// 都没有时用片名色调的中性占位。进度条贴在封面底部。
class WatchThumb extends StatefulWidget {
  final Film film;
  final String source;
  final double progress;
  /// 只在「继续观看」传入：没有缓存帧时，按观看记录进度后台补一帧。
  final Future<bool> Function()? onMissingFrame;
  const WatchThumb(
    this.film, {
    super.key,
    required this.source,
    this.progress = 0,
    this.onMissingFrame,
  });

  @override
  State<WatchThumb> createState() => _WatchThumbState();
}

class _WatchThumbState extends State<WatchThumb> {
  File? _frame;
  DateTime? _stamp;
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WatchThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.film.id != widget.film.id ||
        oldWidget.source != widget.source ||
        oldWidget.progress != widget.progress) {
      _frame = null;
      _stamp = null;
      _requested = false;
      _load();
    }
  }

  Future<void> _load() async {
    final file = await WatchFrames.file(widget.source, widget.film.id);
    DateTime? stamp;
    if (file != null) {
      try {
        stamp = file.lastModifiedSync();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _frame = file;
      _stamp = stamp;
    });
    _requestFrameIfMissing();
  }

  void _requestFrameIfMissing() {
    final fetch = widget.onMissingFrame;
    if (_frame != null || fetch == null || _requested) return;
    _requested = true;
    unawaited(
      fetch().then((saved) async {
        if (!mounted || !saved) return;
        await _load();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final frame = _frame;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: posterTones(widget.film.title, theme.brightness),
                ),
              ),
              child: Center(
                child: Icon(
                  Icons.movie_outlined,
                  size: 24,
                  color: muted.withValues(alpha: .5),
                ),
              ),
            ),
            if (frame != null)
              Image.file(
                frame,
                // 文件名固定，内容会随每次退出播放更新，用修改时间换缓存。
                key: ValueKey('${frame.path}:${_stamp?.millisecondsSinceEpoch}'),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                // 帧文件损坏时退回海报，而不是只剩底色。
                errorBuilder: (_, _, _) => _poster(),
              )
            else
              _poster(),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: widget.progress,
                minHeight: 3,
                backgroundColor: Colors.black.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _poster() => widget.film.poster.startsWith('http')
      ? Image.network(
          widget.film.poster,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        )
      : const SizedBox.shrink();
}
