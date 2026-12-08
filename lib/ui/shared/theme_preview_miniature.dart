import 'package:flutter/material.dart';

import '../../core/theme/color_scheme_option.dart';

/// Shared proportional 16:10 miniature visual preview for Warmwood Study and
/// Spatial Cinema, scaling cleanly from 320px mobile cards to wide desktop cards.
class ThemePreviewMiniature extends StatelessWidget {
  const ThemePreviewMiniature({super.key, required this.scheme});

  final ColorSchemeOption scheme;

  @override
  Widget build(BuildContext context) {
    if (scheme == ColorSchemeOption.spatialCinema) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFF36302A),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        padding: const EdgeInsets.all(5),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141414),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 26,
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1D1B),
                    border: Border(
                      right: BorderSide(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      FractionallySizedBox(
                        widthFactor: 0.72,
                        child: Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE50914),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      FractionallySizedBox(
                        widthFactor: 0.85,
                        child: Container(
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.24),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      FractionallySizedBox(
                        widthFactor: 0.64,
                        child: Container(
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Container(
                        height: 7,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                flex: 74,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Column(
                    children: <Widget>[
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              flex: 2,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: <Color>[
                                      Color(0xFF4A3327),
                                      Color(0xFF202024),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: const Color(0xFF26262A),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Expanded(
                        flex: 2,
                        child: Row(
                          children: <Widget>[
                            for (int index = 0; index < 4; index++) ...<Widget>[
                              if (index > 0) const SizedBox(width: 3),
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const <Color>[
                                      Color(0xFF332623),
                                      Color(0xFF252B36),
                                      Color(0xFF2E2A23),
                                      Color(0xFF28282B),
                                    ][index],
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFAF3EA),
        border: Border.all(color: const Color(0x2EA76D48)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 26,
            child: Container(
              color: const Color(0xFFF6E8D7),
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF6846),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(height: 6),
                  FractionallySizedBox(
                    widthFactor: 0.85,
                    child: Container(
                      height: 3.5,
                      decoration: BoxDecoration(
                        color: const Color(0x477D756D),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  FractionallySizedBox(
                    widthFactor: 0.64,
                    child: Container(
                      height: 3.5,
                      decoration: BoxDecoration(
                        color: const Color(0x337D756D),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    height: 7,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF6846),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 74,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        flex: 4,
                        child: Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: const Color(0xFF2C2622),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      const Spacer(flex: 2),
                      Expanded(
                        flex: 3,
                        child: Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: const Color(0x38A76D48),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFEFC),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0x28A76D48)),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                flex: 5,
                                child: Container(
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    color: const Color(0x40171412),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                              const Spacer(flex: 2),
                              Expanded(
                                flex: 3,
                                child: Container(
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF5EFE8),
                                    borderRadius: BorderRadius.circular(2.5),
                                    border: Border.all(
                                      color: const Color(0x28A76D48),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            children: <Widget>[
                              Expanded(
                                flex: 4,
                                child: Container(
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    color: const Color(0x30171412),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                              const Spacer(flex: 4),
                              Expanded(
                                flex: 2,
                                child: Container(
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFF6846),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
