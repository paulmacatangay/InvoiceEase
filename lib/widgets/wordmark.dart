import 'package:flutter/material.dart';

import '../theme.dart';

/// The InvoiceEase wordmark: the app logo followed by "Invoice" in ink and
/// "Ease" in the brand blue (Manrope ExtraBold).
///
/// Same proportions as assets/images/wordmark.svg, drawn with the app font
/// so it stays sharp at any size.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.height = 30, this.onDark = false});

  /// Height of the logo square. The text is sized from it.
  final double height;

  /// Light text for blue or dark backgrounds.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: 'Manrope',
      fontSize: height * 0.70,
      fontWeight: FontWeight.w800,
      letterSpacing: height * 0.70 * -0.019,
      height: 1,
    );

    return Semantics(
      label: 'InvoiceEase',
      header: true,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/images/logo.png', width: height, height: height),
          SizedBox(width: height * 0.27),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Invoice',
                  style: TextStyle(color: onDark ? Colors.white : AppColors.ink),
                ),
                TextSpan(
                  text: 'Ease',
                  style: TextStyle(
                    color: onDark ? const Color(0xFFA9C1F2) : AppColors.brand,
                  ),
                ),
              ],
            ),
            style: style,
            maxLines: 1,
          ),
        ],
      ),
    );
  }
}
