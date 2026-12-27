import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/ks.dart';
import '../design/cloth.dart';
import '../design/parts.dart';
import '../design/theme.dart';

/// Once, the first time: this device's cloth is woven in front of you.
class Welcome extends StatefulWidget {
  const Welcome({super.key});

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> with SingleTickerProviderStateMixin {
  late final Ks _ks = context.ks;
  late final _name = TextEditingController(text: _ks.settings.name);
  late final _weaving = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2300),
  );
  final _picture = Uint8List(pictureCells);

  @override
  void initState() {
    super.initState();
    _weaving.addListener(_weave);
    _ks.me.addListener(_start);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  void _start() {
    if (_ks.me.value == null || _weaving.isAnimating || _weaving.value > 0) {
      return;
    }
    context.isStill ? _weaving.value = 1 : _weaving.forward();
  }

  /// All strips at once, each a little behind the one above.
  void _weave() {
    const strips = 5, across = pictureCells ~/ strips;
    final t = _weaving.value;
    for (var s = 0; s < strips; s++) {
      final done =
          Ease.inOut.transform(((t - s * .07) / .7).clamp(0.0, 1.0)) * across;
      for (var c = 0; c < across; c++) {
        _picture[s * across + c] = ((done - c) * 255).clamp(0, 255).toInt();
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ks.me.removeListener(_start);
    _weaving.dispose();
    _name.dispose();
    super.dispose();
  }

  void _go() {
    if (_name.text.trim().isNotEmpty) _ks.rename(_name.text);
    _ks.settings.setWelcomed();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, wide = context.isWide;
    final me = _ks.me.value?.id;
    final cloth = me == null
        ? const SizedBox.expand()
        : Cloth(id: me, picture: _picture, finished: _weaving.isCompleted);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'This cloth is yours',
          style: (wide ? Type.giant : Type.huge).copyWith(color: d.onField),
        ),
        const SizedBox(height: 10),
        Text(
          'KarlShare just wove it for this device. Others see it when you are '
          'near, and it weaves itself again with every file you send.',
          style: Type.body.copyWith(color: d.onField2),
        ),
        const SizedBox(height: 28),
        Text(
          'Your name for others',
          style: Type.label.copyWith(color: d.onField),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _name,
          maxLength: 40,
          style: Type.name,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _go(),
          decoration: InputDecoration(
            counterText: '',
            fillColor: d.fieldRaised,
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: KsButton('Start sharing', height: 64, onPressed: _go),
        ),
      ],
    );
    return Scaffold(
      backgroundColor: d.field,
      body: wide
          ? Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Center(child: SizedBox(height: 460, child: cloth)),
                ),
                Expanded(
                  flex: 4,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(56),
                      child: words,
                    ),
                  ),
                ),
              ],
            )
          : SafeArea(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        SizedBox(
                          height: (box.maxHeight * .42).clamp(180.0, 360.0),
                          child: cloth,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
                          child: words,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
