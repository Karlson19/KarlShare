import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../design/hanging.dart';
import '../design/loose.dart';
import '../design/parts.dart';
import '../design/theme.dart';

/// Your own cloth on its rod, to pull off and give away. The [words] below or
/// beside it say what happens next.
class PullOff extends StatelessWidget {
  const PullOff({
    super.key,
    required this.away,
    required this.onTaken,
    required this.words,
    this.share = .48,
  });

  /// It is in the hand of the person here.
  final bool away;
  final VoidCallback onTaken;
  final Widget words;

  /// How much of the height of a phone's screen it may take.
  final double share;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, wide = context.isWide;
    return LayoutBuilder(
      builder: (context, box) {
        final width = min(wide ? 420.0 : 300.0, box.maxWidth - 72);
        final height = min(width * 1.2, box.maxHeight * (wide ? .66 : share));
        final cloth = SizedBox(
          height: height + 32,
          child: Align(
            alignment: Alignment.topCenter,
            child: Semantics(
              button: !away,
              label: away ? 'The rod is empty' : 'KarlShare, on its rod',
              onTap: away ? null : onTaken,
              excludeSemantics: true,
              child: LooseCloth(
                context.ks.me.value?.id ?? '',
                width: width,
                height: height,
                away: away,
                onTaken: onTaken,
              ),
            ),
          ),
        );
        return UnderBars(
          bottom: d.field,
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              top: wide ? 40 : 12,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Rod(),
                if (wide)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 460, child: cloth),
                            const SizedBox(width: 72),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 72),
                                child: words,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else ...[
                  cloth,
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: words,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
