import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/jobs.dart';
import '../core/platform.dart';
import '../core/saver.dart';
import 'look.dart';
import 'smooth.dart';

export 'look.dart';
export 'smooth.dart';

double get ctl => isPhone ? 40 : 30;
final radius = BorderRadius.circular(3);

/// Tells its child whether the pointer is over it.
class Hover extends StatefulWidget {
  const Hover({super.key, required this.builder, this.onTap, this.onLong, this.onRight, this.cursor = SystemMouseCursors.click});
  final Widget Function(bool h) builder;
  final VoidCallback? onTap, onLong;
  final void Function(Offset at)? onRight;
  final MouseCursor cursor;
  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool h = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.onTap == null ? MouseCursor.defer : widget.cursor,
    onEnter: (_) => setState(() => h = true),
    onExit: (_) => setState(() => h = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLong,
      onSecondaryTapUp: widget.onRight == null ? null : (d) => widget.onRight!(d.globalPosition),
      child: widget.builder(h),
    ),
  );
}

enum BtnKind { main, normal, ghost, danger }

class Btn extends StatefulWidget {
  const Btn(this.label, {super.key, this.onTap, this.icon, this.kind = BtnKind.normal, this.tip, this.dense = false});
  const Btn.main(this.label, {super.key, this.onTap, this.icon, this.tip, this.dense = false}) : kind = BtnKind.main;
  const Btn.ghost(this.label, {super.key, this.onTap, this.icon, this.tip, this.dense = false}) : kind = BtnKind.ghost;
  const Btn.danger(this.label, {super.key, this.onTap, this.icon, this.tip, this.dense = false}) : kind = BtnKind.danger;
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final BtnKind kind;
  final String? tip;
  final bool dense;
  @override
  State<Btn> createState() => _BtnState();
}

class _BtnState extends State<Btn> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null, k = widget.kind;
    // The main button is paper on ink, not the accent: that's kept for what's new or selected.
    final fg = switch (k) { BtnKind.main => tk.ground, BtnKind.ghost => hover ? tk.text : tk.sec, BtnKind.danger => lk.danger, _ => tk.text };
    final bg = switch (k) {
      BtnKind.main => hover ? Color.lerp(tk.text, tk.sec, 0.35)! : tk.text,
      BtnKind.ghost => hover ? tk.raised : Colors.transparent,
      BtnKind.danger => hover ? lk.danger.withValues(alpha: 0.12) : Colors.transparent,
      _ => hover ? tk.raised2 : tk.raised,
    };
    Widget w = Opacity(
      opacity: on ? 1 : 0.45,
      child: FocusableActionDetector(
        enabled: on,
        onShowFocusHighlight: (v) => setState(() => focus = v),
        onShowHoverHighlight: (v) => setState(() => hover = v),
        mouseCursor: on ? SystemMouseCursors.click : SystemMouseCursors.basic,
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: widget.dense ? ctl - 4 : ctl, minWidth: ctl),
            padding: EdgeInsets.symmetric(horizontal: widget.label.isEmpty ? 6 : (isPhone ? 14 : 12), vertical: 3),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: Border.all(color: focus ? lk.acc : (k == BtnKind.danger ? lk.danger.withValues(alpha: 0.5) : (k == BtnKind.normal ? tk.line2 : Colors.transparent)), width: focus ? 2 : 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) Icon(widget.icon, size: 17, color: fg),
                if (widget.icon != null && widget.label.isNotEmpty) const SizedBox(width: 7),
                if (widget.label.isNotEmpty) Flexible(child: Text(widget.label, style: ts(w: FontWeight.w600, c: fg, h: 1.2), textAlign: TextAlign.center)),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.tip != null) w = Tooltip(message: widget.tip!, child: w);
    return w;
  }
}

class IconBtn extends StatelessWidget {
  const IconBtn(this.icon, {super.key, this.onTap, required this.tip, this.on = false, this.size = 19, this.color});
  final IconData icon;
  final VoidCallback? onTap;
  final String tip;
  final bool on;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: Hover(
      onTap: onTap,
      builder: (h) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Container(
          width: ctl + 2, height: ctl, alignment: Alignment.center,
          decoration: BoxDecoration(color: h ? tk.raised : null, borderRadius: radius),
          child: Icon(icon, size: size, color: color ?? (on ? lk.acc : (h ? tk.text : tk.sec))),
        ),
      ),
    ),
  );
}

/// Words side by side, the chosen one underlined in the accent.
class Tabs<T> extends StatelessWidget {
  const Tabs({super.key, required this.value, required this.items, required this.onChange, this.big = false});
  final T value;
  final List<(T, String, int?)> items;
  final void Function(T) onChange;
  final bool big;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (v, label, n) in items)
          Hover(
            onTap: () => onChange(v),
            builder: (h) => Container(
              margin: const EdgeInsets.only(right: 18),
              padding: EdgeInsets.fromLTRB(1, isPhone ? 9 : 5, 1, isPhone ? 8 : 5),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: v == value ? lk.acc : Colors.transparent, width: 2))),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: label),
                  if (n != null) TextSpan(text: '  ${n > 9999 ? '${(n / 1000).toStringAsFixed(1)}K' : n}', style: ts(size: lk.uiSize - 1.5, c: v == value ? lk.acc : tk.faint, tab: true)),
                ]),
                style: big ? hs(19, c: v == value || h ? tk.text : tk.sec) : ts(w: v == value ? FontWeight.w600 : null, c: v == value || h ? tk.text : tk.sec),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A choice from a list, as a button that opens a menu.
class Pick<T> extends StatelessWidget {
  const Pick({super.key, required this.value, required this.items, required this.onChange, this.label = '', this.icon});
  final T value;
  final Map<T, String> items;
  final void Function(T) onChange;
  final String label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Builder(
    builder: (c) => Hover(
      onTap: () async {
        final r = await menuAt<T>(c, [for (final e in items.entries) MenuRow(e.key, e.value, on: e.key == value)]);
        if (r != null) onChange(r.v);
      },
      builder: (h) => Container(
        constraints: BoxConstraints(minHeight: ctl),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: h ? tk.raised2 : tk.raised, borderRadius: radius, border: Border.all(color: tk.line2)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(icon, size: 16, color: tk.sec)),
            Flexible(child: Text.rich(TextSpan(children: [if (label.isNotEmpty) TextSpan(text: '$label  ', style: ts(c: tk.faint)), TextSpan(text: items[value] ?? '')]), style: ts(), maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 4),
            Icon(Icons.expand_more, size: 16, color: tk.sec),
          ],
        ),
      ),
    ),
  );
}

class MenuRow<T> {
  MenuRow(this.v, this.label, {this.icon, this.on = false, this.danger = false, this.note = '', this.line = false});
  final T v;
  final String label, note;
  final IconData? icon;
  final bool on, danger, line;
}

/// A menu under the widget at [c], or at a point. A sheet from the bottom on the phone.
Future<MenuRow<T>?> menuAt<T>(BuildContext c, List<MenuRow<T>> rows, {Offset? at, String? title}) async {
  Widget row(BuildContext x, MenuRow<T> r) => Hover(
    onTap: () => Navigator.pop(x, r),
    builder: (h) => Container(
      constraints: BoxConstraints(minHeight: isPhone ? 48 : 32),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(color: h ? tk.raised2 : null, border: r.line ? Border(top: BorderSide(color: tk.line)) : null),
      child: Row(
        children: [
          if (r.icon != null) ...[Icon(r.icon, size: 18, color: r.danger ? lk.danger : tk.sec), const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(r.label, style: ts(c: r.danger ? lk.danger : tk.text, w: r.on ? FontWeight.w600 : null)),
                if (r.note.isNotEmpty) Text(r.note, style: ts(size: lk.uiSize - 1.5, c: tk.faint)),
              ],
            ),
          ),
          if (r.on) Icon(Icons.check, size: 16, color: lk.acc),
        ],
      ),
    ),
  );
  if (isPhone) {
    return showModalBottomSheet<MenuRow<T>>(
      context: c,
      backgroundColor: tk.panel,
      isScrollControlled: true,
      constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(c).height * 0.8),
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.vertical(top: Radius.circular(10)), side: BorderSide(color: tk.line2)),
      builder: (x) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 10),
          children: [if (title != null) Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 10), child: Text(title, style: hs(19), maxLines: 3, overflow: TextOverflow.ellipsis)), for (final r in rows) row(x, r)],
        ),
      ),
    );
  }
  final screen = MediaQuery.sizeOf(c);
  Offset o;
  if (at != null) {
    o = at;
  } else {
    final box = c.findRenderObject()! as RenderBox;
    o = box.localToGlobal(Offset(0, box.size.height + 3));
  }
  const w = 290.0;
  final guess = (rows.length * 34.0 + rows.where((r) => r.note.isNotEmpty).length * 18 + 12).clamp(40.0, screen.height * 0.6);
  final up = o.dy + guess > screen.height - 10;
  return showDialog<MenuRow<T>>(
    context: c,
    barrierColor: Colors.transparent,
    builder: (x) => Stack(
      children: [
        Positioned(
          left: o.dx.clamp(8, (screen.width - w - 8).clamp(8, 1e9)).toDouble(),
          top: up ? null : o.dy,
          bottom: up ? 10 : null,
          child: Material(
            color: tk.panel,
            elevation: 10,
            shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: tk.line2)),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: w, minWidth: w, maxHeight: screen.height * 0.6),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 5), children: [for (final r in rows) row(x, r)]),
            ),
          ),
        ),
      ],
    ),
  );
}

class Field extends StatelessWidget {
  const Field({super.key, required this.controller, this.hint = '', this.onChanged, this.onSubmit, this.autofocus = false, this.focus, this.icon, this.lines = 1, this.secret = false, this.onClear});
  final TextEditingController controller;
  final String hint;
  final void Function(String)? onChanged, onSubmit;
  final VoidCallback? onClear;
  final bool autofocus, secret;
  final FocusNode? focus;
  final IconData? icon;
  final int lines;
  @override
  Widget build(BuildContext context) => TextField(
    controller: controller, focusNode: focus, autofocus: autofocus, onChanged: onChanged, onSubmitted: onSubmit, obscureText: secret, maxLines: secret ? 1 : lines, minLines: 1, style: ts(), cursorColor: lk.acc,
    decoration: InputDecoration(
      isDense: true, filled: true, fillColor: tk.panel, hoverColor: tk.panel, hintText: hint, hintStyle: ts(c: tk.faint),
      prefixIcon: icon == null ? null : Icon(icon, size: 17, color: tk.faint),
      prefixIconConstraints: const BoxConstraints(minWidth: 34),
      suffixIcon: onClear == null ? null : ListenableBuilder(listenable: controller, builder: (_, _) => controller.text.isEmpty ? const SizedBox.shrink() : IconBtn(Icons.close, tip: 'Clear', size: 16, onTap: () { controller.clear(); onClear!(); })),
      suffixIconConstraints: BoxConstraints(maxHeight: ctl),
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: isPhone ? 11 : 8),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: tk.line2)),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: lk.acc, width: 1.5)),
    ),
  );
}

class Tick extends StatelessWidget {
  const Tick(this.on, {super.key, this.onTap});
  final bool? on;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: onTap,
    builder: (h) => Padding(
      padding: EdgeInsets.all(isPhone ? 11 : 5),
      child: Container(
        width: 18, height: 18,
        decoration: BoxDecoration(color: on != false ? lk.acc : (h ? tk.raised2 : null), borderRadius: BorderRadius.circular(2), border: Border.all(color: on != false ? lk.acc : tk.line2, width: 1.5)),
        child: on == null ? Icon(Icons.remove, size: 14, color: lk.onAcc) : (on! ? Icon(Icons.check, size: 14, color: lk.onAcc) : null),
      ),
    ),
  );
}

/// A setting with a switch.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.label, this.note = '', required this.on, required this.onChange});
  final String label, note;
  final bool on;
  final void Function(bool) onChange;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: () => onChange(!on),
    builder: (h) => Padding(
      padding: EdgeInsets.symmetric(vertical: isPhone ? 10 : 7),
      child: Row(
        children: [
          Expanded(child: Labelled(label, note)),
          const SizedBox(width: 14),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150), width: 38, height: 20, padding: const EdgeInsets.all(2), alignment: on ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(color: on ? lk.acc : (h ? tk.raised2 : tk.raised), borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? lk.acc : tk.line2)),
            child: Container(width: 14, height: 14, decoration: BoxDecoration(color: on ? lk.onAcc : tk.sec, shape: BoxShape.circle)),
          ),
        ],
      ),
    ),
  );
}

class Labelled extends StatelessWidget {
  const Labelled(this.label, this.note, {super.key});
  final String label, note;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [Text(label, style: ts(w: FontWeight.w600)), if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(note, style: ts(c: tk.sec, size: lk.uiSize - 1)))],
  );
}

/// A setting with its control on the right (underneath when there's no room).
class SetRow extends StatelessWidget {
  const SetRow(this.label, {super.key, this.note = '', required this.child});
  final String label, note;
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: isPhone ? 10 : 7),
    child: LayoutBuilder(
      builder: (_, c) => c.maxWidth < 520
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Labelled(label, note), const SizedBox(height: 8), child])
          : Row(children: [Expanded(child: Labelled(label, note)), const SizedBox(width: 20), Flexible(child: Align(alignment: Alignment.centerRight, child: child))]),
    ),
  );
}

class Stepper1 extends StatelessWidget {
  const Stepper1({super.key, required this.value, required this.min, required this.max, required this.step, required this.onChange, this.unit = ''});
  final double value, min, max, step;
  final void Function(double) onChange;
  final String unit;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconBtn(Icons.remove, tip: 'Less', onTap: value <= min ? null : () => onChange((value - step).clamp(min, max))),
      SizedBox(width: 66, child: Text('${value == value.roundToDouble() ? value.toInt() : value.toStringAsFixed(1)}$unit', textAlign: TextAlign.center, style: ts(w: FontWeight.w600, tab: true))),
      IconBtn(Icons.add, tip: 'More', onTap: value >= max ? null : () => onChange((value + step).clamp(min, max))),
    ],
  );
}

/// The bar. Null: how much there is isn't known, so it slides instead.
class Bar extends StatefulWidget {
  const Bar(this.value, {super.key, this.height = 5, this.color});
  final double? value;
  final double height;
  final Color? color;
  @override
  State<Bar> createState() => _BarState();
}

class _BarState extends State<Bar> with SingleTickerProviderStateMixin {
  AnimationController? _c;
  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value, col = widget.color ?? lk.acc;
    if (v == null) {
      _c ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
    } else {
      _c?.dispose();
      _c = null;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.height / 2),
      child: Container(
        height: widget.height, color: tk.raised2,
        child: LayoutBuilder(
          builder: (_, b) => v != null
              ? Align(alignment: Alignment.centerLeft, child: Container(width: b.maxWidth * v.clamp(0, 1), color: col))
              : AnimatedBuilder(animation: _c!, builder: (_, _) => Transform.translate(offset: Offset(b.maxWidth * (_c!.value * 1.35 - 0.35), 0), child: Align(alignment: Alignment.centerLeft, child: Container(width: b.maxWidth * 0.35, color: col)))),
        ),
      ),
    );
  }
}

/// Bar, percentage, what's happening, time elapsed and time left.
class ProgressBlock extends StatelessWidget {
  const ProgressBlock({super.key, required this.fraction, required this.detail, required this.elapsed, this.left, this.paused = false, this.stalledFor, this.trailing});
  final double? fraction;
  final String detail;
  final Duration elapsed;
  final Duration? left;
  final bool paused;
  final int? stalledFor;
  final Widget? trailing;
  static String times(double? f, Duration elapsed, Duration? left, bool paused, int? stalled) => paused
      ? 'Paused · ${formatDuration(elapsed)} elapsed'
      : stalled != null
      ? 'No progress for $stalled s · ${formatDuration(elapsed)} elapsed'
      : '${formatDuration(elapsed)} elapsed · ${f == null ? 'size not known yet' : left == null ? 'working out time left…' : humanLeft(left)}';
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (detail.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 5), child: Text(detail, style: ts(c: tk.sec, tab: true), maxLines: 2, overflow: TextOverflow.ellipsis)),
      Row(
        children: [
          Expanded(child: Bar(fraction, color: paused ? tk.line2 : null)),
          const SizedBox(width: 10),
          SizedBox(width: 40, child: Text(fraction == null ? '' : '${(fraction! * 100).floor()}%', textAlign: TextAlign.right, style: ts(w: FontWeight.w600, tab: true))),
          ?trailing,
        ],
      ),
      const SizedBox(height: 4),
      Text(times(fraction, elapsed, left, paused, stalledFor), style: ts(size: lk.uiSize - 1.5, c: stalledFor != null ? lk.warn : tk.faint, tab: true)),
    ],
  );
}

class Chip1 extends StatelessWidget {
  const Chip1(this.label, {super.key, this.on = false, this.not = false, this.onTap, this.onClose, this.icon, this.color});
  final String label;
  final bool on, not;
  final VoidCallback? onTap, onClose;
  final IconData? icon;
  final Color? color;
  @override
  Widget build(BuildContext context) => Hover(
    onTap: onTap,
    builder: (h) {
      final c = color ?? (on ? lk.acc : (h && onTap != null ? tk.text : tk.sec));
      return Container(
        constraints: BoxConstraints(minHeight: isPhone ? 34 : 24),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(color: on ? lk.acc.withValues(alpha: 0.12) : (h && onTap != null ? tk.raised : null), borderRadius: radius, border: Border.all(color: on ? lk.acc.withValues(alpha: 0.7) : tk.line2)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) Padding(padding: const EdgeInsets.only(right: 5), child: Icon(icon, size: 14, color: c)),
            Flexible(child: Text(label, style: ts(size: lk.uiSize - 1, c: c).copyWith(decoration: not ? TextDecoration.lineThrough : null), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (onClose != null) Hover(onTap: onClose, builder: (_) => Padding(padding: const EdgeInsets.only(left: 5), child: Icon(Icons.close, size: 13, color: c))),
          ],
        ),
      );
    },
  );
}

class Empty extends StatelessWidget {
  const Empty(this.title, {super.key, this.body = '', this.actions = const []});
  final String title, body;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: hs(26), textAlign: TextAlign.center),
            if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(body, style: ts(c: tk.sec, h: 1.5), textAlign: TextAlign.center)),
            if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 18), child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: actions)),
          ],
        ),
      ),
    ),
  );
}

/// The newspaper's double rule.
class Rule extends StatelessWidget {
  const Rule({super.key, this.double_ = false});
  final bool double_;
  @override
  Widget build(BuildContext context) => double_
      ? Column(mainAxisSize: MainAxisSize.min, children: [Container(height: 2, color: tk.text.withValues(alpha: 0.75)), const SizedBox(height: 2), Container(height: 1, color: tk.line2)])
      : Container(height: 1, color: tk.line);
}

class AppDialog extends StatelessWidget {
  const AppDialog({super.key, required this.title, required this.body, required this.actions, this.width = 460, this.onEnter});
  final String title;
  final Widget body;
  final List<Widget> actions;
  final double width;
  final VoidCallback? onEnter;
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {if (onEnter != null) const SingleActivator(LogicalKeyboardKey.enter): onEnter!},
    child: Focus(
      autofocus: true,
      child: Dialog(
        backgroundColor: tk.panel,
        insetPadding: EdgeInsets.all(isPhone ? 16 : 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5), side: BorderSide(color: tk.line2)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: hs(23)),
                const SizedBox(height: 10),
                Flexible(child: body),
                const SizedBox(height: 18),
                SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: actions)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<bool> confirm(BuildContext c, String title, String body, {String yes = 'OK', bool danger = false}) async =>
    await showDialog<bool>(
      context: c,
      barrierColor: Colors.black54,
      builder: (x) => AppDialog(
        title: title,
        body: SingleChildScrollView(child: Text(body, style: ts(c: tk.sec, h: 1.5))),
        actions: [Btn.ghost('Cancel', onTap: () => Navigator.pop(x, false)), danger ? Btn.danger(yes, onTap: () => Navigator.pop(x, true)) : Btn.main(yes, onTap: () => Navigator.pop(x, true))],
        onEnter: () => Navigator.pop(x, true),
      ),
    ) ??
    false;

Future<String?> ask(BuildContext c, String title, {String body = '', String initial = '', String hint = '', String yes = 'OK', bool secret = false, int lines = 1}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
    context: c,
    barrierColor: Colors.black54,
    builder: (x) => AppDialog(
      title: title,
      body: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(body, style: ts(c: tk.sec, h: 1.5))), Field(controller: t, hint: hint, autofocus: true, secret: secret, lines: lines, onSubmit: (v) => Navigator.pop(x, v.trim()))],
        ),
      ),
      actions: [Btn.ghost('Cancel', onTap: () => Navigator.pop(x)), Btn.main(yes, onTap: () => Navigator.pop(x, t.text.trim()))],
    ),
  );
}

class Toasts extends ChangeNotifier {
  Toasts._();
  static final Toasts I = Toasts._();
  final List<({String text, bool bad, int id, String action, VoidCallback? onAction})> items = [];
  int _id = 0;
  void show(String s, {bool bad = false, String action = '', VoidCallback? onAction}) {
    final id = ++_id;
    items.add((text: s, bad: bad, id: id, action: action, onAction: onAction));
    if (items.length > 3) items.removeAt(0);
    notifyListeners();
    Timer(Duration(seconds: action.isNotEmpty ? 8 : (s.length > 60 ? 7 : 4)), () => drop(id));
  }

  void drop(int id) {
    items.removeWhere((e) => e.id == id);
    notifyListeners();
  }
}

void toast(String s, {bool bad = false, String action = '', VoidCallback? onAction}) => Toasts.I.show(s, bad: bad, action: action, onAction: onAction);

class ToastLayer extends StatelessWidget {
  const ToastLayer({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Toasts.I,
    builder: (_, _) => Positioned(
      right: 14, left: isPhone ? 14 : null, bottom: isPhone ? (Saver.I.busy || Jobs.I.current != null ? 172 : 92) + MediaQuery.paddingOf(context).bottom : 50,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in Toasts.I.items)
              Container(
                margin: const EdgeInsets.only(top: 8),
                constraints: const BoxConstraints(maxWidth: 460),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: tk.raised, borderRadius: radius, border: Border.all(color: t.bad ? lk.danger : tk.line2), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 14, offset: Offset(0, 5))]),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (t.bad) Padding(padding: const EdgeInsets.only(right: 9), child: Icon(Icons.error_outline, size: 17, color: lk.danger)),
                    Flexible(child: Text(t.text, style: ts())),
                    if (t.action.isNotEmpty) Hover(onTap: () { t.onAction?.call(); Toasts.I.drop(t.id); }, builder: (h) => Padding(padding: const EdgeInsets.only(left: 14), child: Text(t.action, style: ts(w: FontWeight.w700, c: lk.acc)))),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// A page that scrolls from anywhere on it, its contents in a centred column.
class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.children, this.width = 860});
  final List<Widget> children;
  final double width;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, c) {
      final side = c.maxWidth > width + 80 ? (c.maxWidth - width) / 2 : (c.maxWidth < 700 ? 16.0 : 40.0);
      return Smooth(builder: (s) => Scrollbar(controller: s, child: ListView(controller: s, padding: EdgeInsets.fromLTRB(side, isPhone ? 14 : 26, side, 50), children: children)));
    },
  );
}

bool get shiftHeld => HardwareKeyboard.instance.isShiftPressed;
bool get ctrlHeld => HardwareKeyboard.instance.isControlPressed;
