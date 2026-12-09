// The Web implementation only participates in Web builds via conditional imports; dart:html is allowed in the app.
// ignore_for_file: avoid_web_libraries_in_flutter

import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:js_util' as js_util;
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';

import 'echarts_live_view_base.dart';

export 'echarts_live_view_base.dart';

/// Each instance uses its own viewType so multiple iframes never share one platform view.
int _nextViewType = 0;

/// Web live ECharts: loads `echarts_host.html` in a same-origin iframe,
/// passes the option via `postMessage`, and falls back to [fallback] automatically on failure or timeout.
class EChartsLiveView extends StatefulWidget {
  const EChartsLiveView({
    super.key,
    required this.caseId,
    required this.option,
    required this.locale,
    required this.fallback,
    this.isDark = false,
    this.backgroundColor,
    this.onStatusChanged,
    this.timeout = const Duration(seconds: 10),
  });

  final String caseId;
  final Map<String, dynamic> option;

  /// The host's current locale; passed to the ECharts language pack (only distinguishes Chinese / English).
  final Locale locale;
  final Widget fallback;
  final bool isDark;
  final Color? backgroundColor;
  final EChartsLiveStatusCallback? onStatusChanged;
  final Duration timeout;

  @override
  State<EChartsLiveView> createState() => _EChartsLiveViewState();
}

class _EChartsLiveViewState extends State<EChartsLiveView> {
  late final String _viewType;
  late final html.IFrameElement _iframe;
  StreamSubscription<html.MessageEvent>? _messages;
  StreamSubscription<html.Event>? _load;
  Timer? _timeout;
  bool _loaded = false;
  bool _failed = false;
  EChartsLiveStatus _status = EChartsLiveStatus.loading;

  @override
  void initState() {
    super.initState();
    _viewType =
        'echarts-live-view-${DateTime.now().microsecondsSinceEpoch}-${_nextViewType++}';
    _iframe = html.IFrameElement()
      ..src = 'echarts_host.html'
      ..title = 'ECharts live chart ${widget.caseId}'
      ..setAttribute('frameborder', '0')
      ..setAttribute('allowtransparency', 'true')
      // Least privilege: only allow script execution (ECharts) and keep same-origin (pairs with the message origin check).
      ..setAttribute('sandbox', 'allow-scripts allow-same-origin')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.border = '0'
      ..style.display = 'block'
      ..style.backgroundColor = 'transparent';
    _load = _iframe.onLoad.listen((_) => _handleLoaded());
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _iframe,
    );
    _messages = html.window.onMessage.listen(_handleMessage);
    _timeout = Timer(widget.timeout, _handleTimeout);
  }

  @override
  void didUpdateWidget(EChartsLiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.option != widget.option ||
        oldWidget.locale != widget.locale ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.backgroundColor != widget.backgroundColor) {
      _sendRender();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _messages?.cancel();
    _load?.cancel();
    if (_loaded) {
      _post(<String, dynamic>{'type': 'dispose'});
    }
    super.dispose();
  }

  void _handleLoaded() {
    if (_loaded || _failed) return;
    _loaded = true;
    _sendRender();
  }

  void _handleMessage(html.MessageEvent event) {
    // After falling back, stop accepting messages so a late message can't flip the state/title back to live.
    if (_failed) return;
    // Only accept messages from this iframe so multiple instances on the same page don't cross-talk.
    // dart:html wraps event.source / contentWindow into different Dart objects,
    // and Dart `==` is not JS strict equality; read the underlying WindowProxy via js_util and compare that.
    final Object? source = js_util.getProperty<Object?>(event, 'source');
    final Object? expected =
        js_util.getProperty<Object?>(_iframe, 'contentWindow');
    if (source == null ||
        expected == null ||
        !js_util.strictEqual<Object?>(source, expected)) {
      return;
    }
    final Object? data = event.data;
    if (data is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    switch (decoded['type']) {
      case 'ready':
        _handleLoaded();
      case 'rendered':
        _timeout?.cancel();
        _setStatus(EChartsLiveStatus.live);
      case 'error':
        _fail();
    }
  }

  void _sendRender() {
    if (!_loaded || _failed || !mounted) return;
    try {
      _post(<String, dynamic>{
        'type': 'render',
        'option': widget.option,
        'locale': widget.locale.languageCode == 'zh' ? 'ZH' : 'EN',
        'theme': widget.isDark ? 'dark' : null,
        'backgroundColor': _cssColor(widget.backgroundColor),
      });
    } catch (_) {
      _fail();
    }
  }

  void _post(Map<String, dynamic> payload) {
    // Only send to the same-origin iframe; never use '*'.
    _iframe.contentWindow?.postMessage(
      jsonEncode(payload),
      html.window.location.origin,
    );
  }

  void _handleTimeout() {
    if (_status == EChartsLiveStatus.live) return;
    _fail();
  }

  void _fail() {
    if (!mounted || _failed) return;
    _timeout?.cancel();
    _setStatus(EChartsLiveStatus.fallback);
    setState(() => _failed = true);
  }

  void _setStatus(EChartsLiveStatus status) {
    if (!mounted || _status == status) return;
    setState(() => _status = status);
    widget.onStatusChanged?.call(status);
  }

  static String? _cssColor(Color? color) {
    if (color == null) return null;
    final int value = color.value;
    final int red = (value >> 16) & 0xFF;
    final int green = (value >> 8) & 0xFF;
    final int blue = value & 0xFF;
    final int alpha = (value >> 24) & 0xFF;
    if (alpha == 0xFF) {
      return '#${value.toRadixString(16).padLeft(8, '0').substring(2)}';
    }
    return 'rgba($red, $green, $blue, ${(alpha / 255).toStringAsFixed(3)})';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    return ColoredBox(
      color: widget.backgroundColor ?? Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          HtmlElementView(viewType: _viewType),
          if (_status == EChartsLiveStatus.loading)
            ColoredBox(
              color: widget.backgroundColor ?? Colors.transparent,
              child: const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
