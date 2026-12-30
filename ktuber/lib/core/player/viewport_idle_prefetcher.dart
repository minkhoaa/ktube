import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/player/providers/player_provider.dart';
import '../innertube/models/video_item.dart';

enum PrefetchVideoState {
  accepted,
  extracting,
  cached,
  prepared,
  frameReady,
  failed,
}

class ViewportIdlePrefetcher {
  static const delay = Duration(milliseconds: 350);
  static const dedupeWindow = Duration(seconds: 20);

  ViewportIdlePrefetcher({
    required this.visibleVideos,
    required this.prefetch,
    DateTime Function()? clock,
    this.onStateChanged,
  }) : _now = clock ?? DateTime.now;

  final Iterable<VideoItem> Function() visibleVideos;
  final Future<bool> Function(List<VideoItem>) prefetch;
  final DateTime Function() _now;
  final void Function(String videoId, PrefetchVideoState state)? onStateChanged;
  Timer? _timer;
  List<String>? _lastIds;
  DateTime? _lastDispatchedAt;
  final Map<String, PrefetchVideoState> _videoStates =
      <String, PrefetchVideoState>{};
  int _dispatchGeneration = 0;
  bool _disposed = false;

  bool get isScheduled => _timer != null;

  PrefetchVideoState? stateFor(String videoId) => _videoStates[videoId.trim()];

  Map<String, PrefetchVideoState> get videoStates =>
      Map.unmodifiable(_videoStates);

  void recordState(String videoId, PrefetchVideoState state) {
    final id = videoId.trim();
    if (id.isEmpty) return;
    _videoStates[id] = state;
    onStateChanged?.call(id, state);
  }

  void schedule({bool force = false, bool initial = false}) {
    cancel();
    if (_disposed) return;
    _timer = Timer(initial ? const Duration(milliseconds: 80) : delay, () {
      _timer = null;
      final candidates = <String, VideoItem>{};
      for (final video in visibleVideos()) {
        final id = video.id.trim();
        if (id.isEmpty) continue;
        candidates.putIfAbsent(id, () => video);
        if (candidates.length == 2) break;
      }
      final ids = candidates.keys.toList();
      if (ids.isEmpty ||
          !force &&
              listEquals(ids, _lastIds) &&
              _now().difference(_lastDispatchedAt!) < dedupeWindow) {
        return;
      }
      unawaited(_dispatch(ids, candidates.values.toList()));
    });
  }

  Future<void> _dispatch(List<String> ids, List<VideoItem> videos) async {
    final generation = ++_dispatchGeneration;
    try {
      final accepted = await prefetch(videos);
      if (generation != _dispatchGeneration || _disposed) return;
      if (accepted) {
        for (final id in ids) {
          final existing = _videoStates[id];
          if (existing == null || existing == PrefetchVideoState.failed) {
            recordState(id, PrefetchVideoState.accepted);
          }
        }
        _lastIds = ids;
        _lastDispatchedAt = _now();
      } else {
        for (final id in ids) {
          recordState(id, PrefetchVideoState.failed);
        }
      }
    } catch (_) {
      if (generation != _dispatchGeneration || _disposed) return;
      for (final id in ids) {
        recordState(id, PrefetchVideoState.failed);
      }
    }
  }

  void clearLastDispatch() {
    _dispatchGeneration++;
    _lastIds = null;
    _lastDispatchedAt = null;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    cancel();
    clearLastDispatch();
    _disposed = true;
  }
}

class ViewportPrefetch extends ConsumerStatefulWidget {
  const ViewportPrefetch({
    super.key,
    this.tabIndex,
    this.eagerInitial = false,
    this.onlyWhenExpanded = false,
    this.canPrefetch,
    this.prefetch,
    required this.child,
  });

  final int? tabIndex;
  final bool eagerInitial;
  final bool onlyWhenExpanded;
  final bool Function()? canPrefetch;
  final Future<bool> Function(List<VideoItem>)? prefetch;
  final Widget child;

  @override
  ConsumerState<ViewportPrefetch> createState() => _ViewportPrefetchState();
}

class _ViewportPrefetchState extends ConsumerState<ViewportPrefetch> {
  final _rows = <_ViewportPrefetchVideoState>{};
  late final _prefetcher = ViewportIdlePrefetcher(
    visibleVideos: _visibleVideos,
    prefetch: (videos) => widget.prefetch != null
        ? widget.prefetch!(videos)
        : ref
              .read(playerProvider.notifier)
              .prefetchWatchCandidates(videos, deduplicate: false),
  );
  TabController? _tabs;
  bool _wasActive = false;
  bool _initialViewport = false;
  double? _lastPixels;
  double? _lastViewportDimension;

  bool get _isActive {
    final expanded = ref.read(playerExpandedProvider);
    if (widget.canPrefetch?.call() == false ||
        (widget.onlyWhenExpanded ? !expanded : expanded) ||
        ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled) {
      return false;
    }
    final tabs = _tabs;
    return tabs == null ||
        tabs.index == widget.tabIndex &&
            !tabs.indexIsChanging &&
            tabs.offset.abs() < 0.001;
  }

  @override
  void didUpdateWidget(ViewportPrefetch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onlyWhenExpanded != oldWidget.onlyWhenExpanded ||
        widget.canPrefetch != oldWidget.canPrefetch) {
      _schedule();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = widget.tabIndex == null
        ? null
        : DefaultTabController.of(context);
    if (_tabs != tabs) {
      _tabs?.animation?.removeListener(_schedule);
      _tabs?.removeListener(_schedule);
      _tabs = tabs;
      tabs?.animation?.addListener(_schedule);
      tabs?.addListener(_schedule);
    }
    _schedule();
  }

  void _schedule() {
    if (!mounted) return;
    final active = _isActive;
    if (active && !_wasActive) {
      _prefetcher.clearLastDispatch();
      _initialViewport = widget.eagerInitial;
    }
    _wasActive = active;
    if (active && _rows.isNotEmpty) {
      _prefetcher.schedule(initial: _initialViewport);
    } else {
      _prefetcher.cancel();
    }
  }

  bool _onNotification(Notification notification) {
    if (notification is ScrollNotification &&
        notification.metrics.axis == Axis.vertical) {
      _lastPixels = notification.metrics.pixels;
      _lastViewportDimension = notification.metrics.viewportDimension;
      if (notification is ScrollStartNotification ||
          notification is ScrollUpdateNotification ||
          notification is OverscrollNotification) {
        _initialViewport = false;
        _prefetcher.cancel();
      } else if (notification is ScrollEndNotification) {
        _schedule();
      }
    } else if (notification is ScrollMetricsNotification &&
        notification.metrics.axis == Axis.vertical) {
      final metrics = notification.metrics;
      final unchanged =
          (metrics.pixels - (_lastPixels ?? double.infinity)).abs() < 1.0 &&
          (metrics.viewportDimension -
                      (_lastViewportDimension ?? double.infinity))
                  .abs() <
              1.0;
      _lastPixels = metrics.pixels;
      _lastViewportDimension = metrics.viewportDimension;
      if (!_prefetcher.isScheduled || !unchanged) _schedule();
    }
    return false;
  }

  Iterable<VideoItem> _visibleVideos() {
    final bounds = context.findRenderObject();
    if (!_isActive || bounds is! RenderBox || !bounds.hasSize) return const [];
    _initialViewport = false;
    final viewport = _globalRect(bounds);
    final visible = <({VideoItem video, double top})>[];
    for (final row in _rows) {
      final box = row.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final RenderObject? scrollViewport = RenderAbstractViewport.maybeOf(box);
      if (scrollViewport is! RenderBox || !scrollViewport.hasSize) continue;
      final clipped = _globalRect(
        box,
      ).intersect(_globalRect(scrollViewport)).intersect(viewport);
      if (clipped.isEmpty) continue;
      if (row._scrollable?.position.isScrollingNotifier.value == true) {
        return const [];
      }
      visible.add((video: row.widget.video, top: clipped.top));
    }
    visible.sort((a, b) => a.top.compareTo(b.top));
    return visible.map((row) => row.video);
  }

  static Rect _globalRect(RenderBox box) => MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );

  @override
  void dispose() {
    _tabs?.animation?.removeListener(_schedule);
    _tabs?.removeListener(_schedule);
    _prefetcher.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(playerExpandedProvider);
    if (widget.eagerInitial) {
      ref.listen(playerProvider.select((s) => s.currentVideo?.id), (previous, current) {
        if (previous == null || current != null || !_isActive) return;
        _prefetcher.clearLastDispatch();
        _initialViewport = true;
        _schedule();
      });
    }
    if (_wasActive != _isActive) _schedule();
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _prefetcher.cancel(),
      child: NotificationListener<Notification>(
        onNotification: _onNotification,
        child: _ViewportPrefetchScope(owner: this, child: widget.child),
      ),
    );
  }
}

class _ViewportPrefetchScope extends InheritedWidget {
  const _ViewportPrefetchScope({required this.owner, required super.child});

  final _ViewportPrefetchState owner;

  @override
  bool updateShouldNotify(_ViewportPrefetchScope oldWidget) =>
      owner != oldWidget.owner;
}

class ViewportPrefetchVideo extends StatefulWidget {
  const ViewportPrefetchVideo({
    super.key,
    required this.video,
    required this.child,
  });

  final VideoItem video;
  final Widget child;

  @override
  State<ViewportPrefetchVideo> createState() => _ViewportPrefetchVideoState();
}

class _ViewportPrefetchVideoState extends State<ViewportPrefetchVideo> {
  _ViewportPrefetchState? _owner;
  ScrollableState? _scrollable;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = context
        .dependOnInheritedWidgetOfExactType<_ViewportPrefetchScope>()
        ?.owner;
    _scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    if (owner == _owner) return;
    _owner?._rows.remove(this);
    _owner = owner;
    owner?._rows.add(this);
    owner?._schedule();
  }

  @override
  void didUpdateWidget(ViewportPrefetchVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.video.id != oldWidget.video.id) _owner?._schedule();
  }

  @override
  void dispose() {
    _owner?._rows.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
