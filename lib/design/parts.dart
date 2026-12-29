import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Shrinks a little under a finger, so that the app is felt to listen.
class Press extends StatefulWidget {
  const Press({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && (widget.enabled || !v)) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _set(true),
    onPointerUp: (_) => _set(false),
    onPointerCancel: (_) => _set(false),
    child: AnimatedScale(
      scale: _down && !context.isStill ? .97 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Ease.out,
      child: widget.child,
    ),
  );
}

enum Kind {
  /// The one thing to do here.
  main,

  /// The other thing.
  tone,

  /// The answer to a question.
  ask,

  /// Quiet, without a ground.
  plain,
}

class KsButton extends StatelessWidget {
  const KsButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.kind = Kind.main,
    this.height = 56,
    this.onWall = false,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Kind kind;
  final double height;

  /// Sits on the wall and not on a surface.
  final bool onWall;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final (ground, ink) = switch (kind) {
      Kind.main => (d.primary, d.onPrimary),
      Kind.tone => (onWall ? d.fieldRaised : d.sunk, d.ink),
      Kind.ask => (Dyes.thread, Dyes.onThread),
      Kind.plain => (Colors.transparent, onWall ? d.onField : d.ink),
    };
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: kind == Kind.plain ? 14 : 22),
      ),
      shape: WidgetStateProperty.resolveWith(
        (s) => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(height > 48 ? 16 : 12),
          side: s.contains(WidgetState.focused)
              ? BorderSide(color: d.ink, width: 2)
              : BorderSide.none,
        ),
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? (kind == Kind.plain ? ground : ground.withValues(alpha: .35))
            : ground,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? ink.withValues(alpha: kind == Kind.main ? .8 : .45)
            : ink,
      ),
      overlayColor: WidgetStateProperty.resolveWith(
        (s) => ink.withValues(
          alpha: s.contains(WidgetState.pressed)
              ? .12
              : s.contains(WidgetState.hovered)
              ? .08
              : 0,
        ),
      ),
      textStyle: WidgetStatePropertyAll(height > 48 ? Type.name : Type.label),
      iconSize: const WidgetStatePropertyAll(22),
      iconColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.disabled) ? ink.withValues(alpha: .5) : ink,
      ),
      splashFactory: InkSparkle.splashFactory,
      elevation: const WidgetStatePropertyAll(0),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final text = Text(
      label,
      maxLines: 2,
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
    );
    return Press(
      enabled: onPressed != null,
      child: icon == null
          ? TextButton(
              onPressed: onPressed,
              style: style,
              autofocus: autofocus,
              child: text,
            )
          : TextButton.icon(
              onPressed: onPressed,
              style: style,
              autofocus: autofocus,
              icon: Icon(icon),
              label: text,
            ),
    );
  }
}

/// An icon that is a button, with its name for those who cannot see it.
class KsIcon extends StatelessWidget {
  const KsIcon(this.icon, this.tip, {super.key, required this.onPressed});

  final IconData icon;
  final String tip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Press(
    child: IconButton(
      icon: Icon(icon),
      tooltip: tip,
      onPressed: onPressed,
      color: context.dyes.onField,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    ),
  );
}

/// One line in a list.
class KsRow extends StatelessWidget {
  const KsRow({
    super.key,
    this.leading,
    required this.title,
    this.support,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.titleColor,
    this.supportColor,
    this.pad = 20,
  });

  final Widget? leading;
  final String title;
  final String? support;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? titleColor;
  final Color? supportColor;
  final double pad;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final row = Padding(
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.name.copyWith(color: titleColor ?? d.ink),
                  ),
                  if (support != null)
                    Text(
                      support!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Type.support.copyWith(
                        color: supportColor ?? d.ink2,
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        ),
      ),
    );
    if (onTap == null && onLongPress == null) return row;
    return InkWell(onTap: onTap, onLongPress: onLongPress, child: row);
  }
}

/// More about one thing: a sheet on a phone, a window on a wide screen.
Future<void> showPanel(BuildContext context, Widget panel) => context.isWide
    ? showDialog(
        context: context,
        builder: (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: panel,
            ),
          ),
        ),
      )
    : showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => panel,
      );

/// What a row is about, where there is no picture of it.
class Glyph extends StatelessWidget {
  const Glyph(this.icon, {super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: context.dyes.sunk,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, color: context.dyes.ink2),
  );
}

/// A page that is all wall: cloth above, words and buttons below.
class Wall extends StatelessWidget {
  const Wall({super.key, required this.child, this.bar, this.toEdge = false});

  final Widget child;
  final PreferredSizeWidget? bar;

  /// The child scrolls behind the system's bar at the bottom.
  final bool toEdge;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    return Scaffold(
      backgroundColor: d.field,
      appBar: bar,
      body: SafeArea(top: bar == null, bottom: !toEdge, child: child),
    );
  }
}

/// Keeps what scrolls apart from what the phone draws over it: the clock above,
/// its three buttons below. The thin line of other phones hides nothing, and
/// gets no ground of its own.
class UnderBars extends StatelessWidget {
  const UnderBars({
    super.key,
    this.top,
    required this.bottom,
    required this.child,
  });

  final Color? top;
  final Color bottom;
  final Widget child;

  static const buttons = ValueKey('ground for the buttons of the phone');

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        child,
        if (top case final top?)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: safe.top,
            child: ColoredBox(color: top),
          ),
        if (safe.bottom >= 36)
          Positioned(
            key: buttons,
            bottom: 0,
            left: 0,
            right: 0,
            height: safe.bottom,
            child: ColoredBox(color: bottom),
          ),
      ],
    );
  }
}

/// Takes the room that is left and asks for none, so that a page still scrolls
/// when there is none. What is inside may then look at how much it got.
class Leftover extends SingleChildRenderObjectWidget {
  const Leftover({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLeftover();
}

class _RenderLeftover extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}

/// The bar of a [Wall]: a way back and nothing else, unless given more.
AppBar wallBar(
  BuildContext context, {
  String? title,
  List<Widget> actions = const [],
  IconData back = Icons.arrow_back_rounded,
  String tip = 'Back',
  VoidCallback? onBack,
}) => AppBar(
  backgroundColor: context.dyes.field,
  foregroundColor: context.dyes.onField,
  leading: IconButton(
    icon: Icon(back),
    tooltip: tip,
    onPressed: onBack ?? () => Navigator.maybePop(context),
  ),
  title: title == null ? null : Text(title),
  actions: [...actions, const SizedBox(width: 8)],
);

/// A few words when there is nothing to show, and what to do about it.
class Blank extends StatelessWidget {
  const Blank({
    super.key,
    required this.title,
    required this.help,
    this.action,
  });

  final String title;
  final String help;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Type.title, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              help,
              textAlign: TextAlign.center,
              style: Type.support.copyWith(color: context.dyes.ink2),
            ),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    ),
  );
}

/// A short note at the bottom that goes away by itself.
void say(BuildContext context, String text) =>
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), width: context.isWide ? 440 : null),
      );

/// One of a few, side by side. The mark slides to what was chosen.
class Choice<T> extends StatelessWidget {
  const Choice(
    this.options, {
    super.key,
    required this.value,
    required this.onChanged,
  });

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final all = options.keys.toList(), at = all.indexOf(value);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: d.sunk,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              alignment: Alignment(at * 2 / (all.length - 1) - 1, 0),
              duration: context.isStill
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: Ease.out,
              child: FractionallySizedBox(
                widthFactor: 1 / all.length,
                heightFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: d.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final o in all)
                Expanded(
                  child: Semantics(
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    selected: o == value,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => onChanged(o),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          options[o]!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Type.label.copyWith(
                            color: o == value ? d.onPrimary : d.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Words as large as they fit in a few lines, without breaking a name in two.
class Headline extends StatelessWidget {
  const Headline(this.text, {super.key, this.color, this.width});

  final String text;
  final Color? color;

  /// The room there is, where it cannot be found out while building.
  final double? width;

  @override
  Widget build(BuildContext context) => switch (width) {
    final width? => _words(context, width),
    null => LayoutBuilder(
      builder: (context, box) => _words(context, box.maxWidth),
    ),
  };

  Widget _words(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final sizes = [if (context.isWide) Type.giant, Type.huge, Type.big];
    final style = sizes.firstWhere(
      (s) => _fits(s, width, scaler, s == Type.big ? 3 : 2),
      orElse: () => Type.title,
    );
    return Semantics(
      header: true,
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(color: color ?? context.dyes.onField),
      ),
    );
  }

  bool _fits(TextStyle style, double width, TextScaler scaler, int lines) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: lines,
    )..layout(maxWidth: width);
    // Its longest word is what it needs at the least.
    final fits = !p.didExceedMaxLines && p.minIntrinsicWidth <= width;
    p.dispose();
    return fits;
  }
}
